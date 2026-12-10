# FreeBSD 15.1 工具链安装与本仓库测试记录

> 采集时间：2026-12-10。测试主机：Proxmox VM111 `freebsd151`（FreeBSD 15.1-RELEASE amd64，4 vCPU / 8 GiB，`192.168.31.22`）。
> 宿主机 CPU 为 Xeon E5-2680 v3，只有 AVX2、没有 AVX-512；本仓库 AVX-512 示例在无硬件时会安全跳过。
> 本文只记录安装步骤和测试结果，不写入口令；本机凭据仍以 `r630-proxmox8` 仓库中的 `*.local.md`（已被 gitignore）为准。
> 简明的测试结论单独记录在 [FreeBSD 15.1 测试运行结论](freebsd15-test-results.md)。

## 1. 登录与 sudo 准备

FreeBSD 默认不带 `sudo`。本机以 `freebsd` 用户公钥登录，`freebsd` 在 `wheel` 组：

```bash
ssh freebsd-vm111          # ~/.ssh/config 别名，HostName 192.168.31.22
id                          # uid=1001(freebsd) groups=...,0(wheel),...
```

VM 的 root 当前为空口令，所以第一次提权不用先装 sudo：从 `freebsd` 会话执行 `su -`（口令提示直接回车），或从 Proxmox 控制台登录 root。然后用 root 安装并配置 sudo：

```bash
pkg install -y sudo
cat > /usr/local/etc/sudoers.d/freebsd <<'EOF'
freebsd ALL=(ALL) ALL
EOF
chmod 440 /usr/local/etc/sudoers.d/freebsd
visudo -c
```

`sudo` 口令就是 `freebsd` 账号自己的登录口令（不是 macOS/CentOS 节点使用的那几条口令；本机口令见 r630-proxmox8 中的本地凭据文件，不进 Git）。之后普通用户可直接：

```bash
sudo pkg install -y ...
```

非交互脚本可这样喂口令：

```bash
printf '%s\n' "$PW" | sudo -S -p '' <command>
```

可选：给 root 装公钥并允许密钥登录（本次测试也这样做了，方便非交互执行）：

```bash
# root 执行
mkdir -p /root/.ssh && chmod 700 /root/.ssh
cat >> /root/.ssh/authorized_keys   # 粘贴自己的公钥
chmod 600 /root/.ssh/authorized_keys
sed -i '' -e 's/^#*PermitRootLogin.*/PermitRootLogin prohibit-password/' /etc/ssh/sshd_config
service sshd reload
```

root 的 SSH 口令仍为空，`PermitRootLogin` 只放开了公钥，没有放开密码。

## 2. 安装工具链

```bash
sudo pkg update
sudo pkg install -y nasm git binutils gmake bash gcc qemu
```

本次实测版本：

| 工具 | FreeBSD 15.1 实测 | 说明 |
|---|---|---|
| NASM | **2.16.03** | Windows 本机是 3.01；仓库用到的语法在两者上都可用 |
| GCC | **14.2.0**（ports） | `/usr/local/bin/gcc`；FreeBSD base 的 `cc` 是 clang |
| Clang | **19.1.7** | base 自带，`cc` 即 clang |
| GNU Make | **4.4.1** | `gmake`；FreeBSD 自带 `make` 是 bmake |
| Bash | **5.3.20** | `docs/baremetal/build.sh` 需要 |
| QEMU | **11.1.2** | `qemu-system-i386`，跑裸机程序用 |
| Git | **2.56.1** | 可选；私有库仍建议用 SSH key 或从本机传包 |

各包说明：

| 包 | 作用 |
|---|---|
| `nasm` | 汇编器；FreeBSD ports 版本比 Windows 安装包旧，但不影响本仓库 |
| `gcc` | 与 Linux CI 对齐的 GCC；也可以用 base 的 clang（`CC=cc`） |
| `gmake` | GNU Make，和 CI 的 `make` 行为一致 |
| `bash` | 裸机脚本的 shebang 是 `#!/usr/bin/env bash` |
| `qemu` | 裸机程序在 `qemu-system-i386` 中运行；依赖较多，首次安装很慢 |
| `binutils` | **可选**。FreeBSD 15 base 的 LLVM `ld`/`objcopy`/`readelf`/`objdump` 已能完成裸机构建；GNU 版本装在 `/usr/local/bin`，但非交互 shell 的 PATH 中 `/usr/bin` 在前，默认仍用 base 工具 |
| `git` | 可选；本仓库是私有库，见第 3 节 |

`qemu` 会带入 `llvm19` 等 100 多个依赖，本次共安装 126 个包，占掉约 5 GiB 磁盘（装完后根分区 30G 用了 8.2G）。

## 3. 部署本仓库

本仓库（`edidada/testasm`）是私有库。两种方式任选：

```bash
# 方式 A：FreeBSD 上已有可用的 GitHub SSH key
git clone git@github.com:edidada/testasm.git ~/testasm

# 方式 B：从 Windows 打包后 scp（本次实测方式）
#   Windows:
#     git -c core.autocrlf=false archive --format=tar.gz -o testasm.tar.gz freebsd
#     scp testasm.tar.gz freebsd-vm111:/home/freebsd/
#   FreeBSD:
mkdir -p ~/testasm && tar -xzf ~/testasm.tar.gz -C ~/testasm
```

> **Windows 打包注意**：Windows 上 `core.autocrlf=true` 时，`git archive` 会把文本文件转成 CRLF。本次第一版包里的 `build.sh` 就带了 CRLF，FreeBSD 上直接报
> `set: pipefail: invalid option name`。打包时加 `-c core.autocrlf=false`，或解包后统一转换：
>
> ```bash
> find ~/testasm -type f \( -name '*.sh' -o -name '*.asm' -o -name '*.c' -o -name '*.S' \
>   -o -name '*.ld' -o -name '*.md' -o -name 'Makefile' -o -name '*.txt' -o -name '*.yml' \) \
>   -exec sed -i '' 's/\r$//' {} +
> ```

## 4. 测试结果

### 4.1 AVX-512 示例（`avx512/`）

```bash
cd ~/testasm
gmake -C avx512 clean
gmake -C avx512 CC=cc          # base clang
gmake -C avx512 check
./avx512/avx512_demo
./avx512/avx512_demo-static
```

实测结果：

| 编译器 | 构建 | `check`（zmm / vpdpbusd） | 运行 |
|---|---|---|---|
| clang 19.1.7（`CC=cc`） | ✅ 动态 + 静态 | 30 / 1 | ✅ 按 CPU 跳过 |
| GCC 14.2.0（`CC=gcc`） | ✅ 动态 + 静态 | 20 / 1 | ✅ 按 CPU 跳过 |

clang 版运行输出：

```text
build : Dec 10 2026 03:48:59
cpu   : avx512f=0 avx512_vnni=0
ref   : f32=-174.836975 i8=-767615
skip  : 当前 CPU 未暴露 AVX-512，运行检查跳过（编译本身已通过）
```

静态版 `avx512_demo-static` 也能正常执行并同样跳过。因为 VM 只暴露 AVX2，运行时按设计打印 `skip` 并以 0 退出；要真正执行 AVX-512 路径，需要换到支持 AVX-512 的宿主/CPU。

FreeBSD 自带 `make`（bmake）也能构建，但会使用 bmake 的默认 `CFLAGS`（实测 `-O2 -pipe`），与 CI 的 `-O2 -Wall -Wextra -std=c11` 不一致；需要和 CI 对齐时用 `gmake`。

> Makefile 里写的是 `CC ?= gcc`，但 GNU make 自带默认值 `CC=cc`，`?=` 不会覆盖它，所以默认实际用的是 `cc`。想用 GCC 必须显式 `CC=gcc`。

### 4.2 裸机程序（`docs/baremetal/`）

```bash
cd ~/testasm
bash docs/baremetal/build.sh
```

实测通过：`nasm -felf32` 汇编、`gcc -m32 -ffreestanding` 编译、`ld -m elf_i386` 链接、`objcopy -O binary` 转换、`qemu-system-i386` 运行全部成功。QEMU 由 `timeout 10` 停止，退出码 124 是脚本预期的结果。

`docs/baremetal/serial.out` 中的程序输出：

```text
Hello from bare metal! (ASM bootstrap + C kernel, running in QEMU)
sum(1..100) = 5050
Bare-metal program finished.
```

补充：FreeBSD 15 的 `/usr/bin/ld` 是 `ld.lld`，实测也接受 `-m elf_i386`，所以不装 `binutils` 也能完成这一步；`objcopy`、`readelf` 同样由 base LLVM 工具提供。

### 4.3 其他示例的适用性

| 文件 | 结果 | 原因 |
|---|---|---|
| `avx512/` | ✅ 构建 + 检查通过；运行按 CPU 跳过 | 唯一与平台无关、可直接在 FreeBSD 跑的完整示例 |
| `docs/baremetal/` | ✅ 构建 + QEMU 运行通过 | 纯 32 位 freestanding 代码 + QEMU |
| `helloworld.asm` | ❌ 不适用于 FreeBSD | 面向 macOS，`nasm -fmacho64` 并调用 `_puts` |
| `hello.asm` | ❌ 不适用于 FreeBSD | 面向 Win64，`nasm -fwin64` + `link.exe` |
| `createfile.asm` | ❌ 不适用于 FreeBSD | 使用 macOS 的 `0x2000000 | syscall` 约定，系统调用号/ABI 与 FreeBSD 不同 |
| `test.sh` | ❌ 不适用于 FreeBSD | Windows 的 `nasm -fwin32` + `link /entry:main` 命令 |

也就是说，仓库当前可直接跨到 FreeBSD 的测试面是 `avx512` 和 `docs/baremetal`；其余文件是 macOS/Windows 教学示例，要在 FreeBSD 上跑需要另写 ELF64/FreeBSD syscall 版本。

## 5. 已知差异与注意事项

1. **`cc` 不是 GCC**：FreeBSD base 的 `cc` 是 clang；需要 GCC 时 `pkg install gcc` 并显式 `CC=gcc`。
2. **`CC ?= gcc` 不生效**：GNU make 内置 `CC=cc`，`?=` 不会覆盖；这是本仓库在 FreeBSD 上默认走 clang 的原因。
3. **`ld` 有两套**：base 是 LLD（`/usr/bin/ld -> ld.lld`），GNU ld 在 `/usr/local/bin/ld`；PATH 顺序默认先用 LLD，实测 LLD 也能完成裸机链接。
4. **`objdump` 有两套**：base LLVM 版和 `binutils` 的 GNU 版都能让 `gmake check` 的 `grep zmm` / `grep vpdpbusd` 通过。
5. **包下载慢**：`qemu` 带入 `llvm19` 等依赖，本次共 126 个包，pkg 下载速度约几百 KB/s，首次安装要留足时间；重试会复用已下载缓存。
6. **没有 AVX-512**：E5-2680 v3 只有 AVX2，`avx512_demo` 走 `skip` 分支，不是构建失败。
7. **CRLF**：Windows 上 `core.autocrlf=true` 时 `git archive` 会产出 CRLF，脚本会报 `set: pipefail: invalid option name`；打包时关闭 autocrlf，或解包后 `sed -i '' 's/\r$//'`。
8. **sudo 首次使用有 lecture**：第一次 `sudo` 会打印提示，属正常现象；之后 15 分钟内免重复输入口令。
9. **NASM 版本差异**：FreeBSD ports 是 2.16.03，Windows 本机是 3.01；本仓库用到的指令/语法在两者上都可用。

## 6. 复现命令汇总

```bash
# 一次性安装
sudo pkg update
sudo pkg install -y nasm git binutils gmake bash gcc qemu

# AVX-512（clang）
cd ~/testasm
gmake -C avx512 clean
gmake -C avx512 CC=cc
gmake -C avx512 check
./avx512/avx512_demo

# AVX-512（GCC）
gmake -C avx512 clean
gmake -C avx512 CC=gcc
gmake -C avx512 check CC=gcc

# 裸机 + QEMU
bash docs/baremetal/build.sh
cat docs/baremetal/serial.out

# 清理构建产物
gmake -C avx512 clean
rm -f docs/baremetal/*.o docs/baremetal/kernel.elf docs/baremetal/kernel.bin docs/baremetal/serial.out
```
