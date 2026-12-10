# FreeBSD 15.1 测试运行结论

> 测试时间：2026-12-10
> 被测分支：`freebsd`
> 测试主机：Proxmox VM111 `freebsd151`，FreeBSD 15.1-RELEASE amd64，4 vCPU / 8 GiB，`192.168.31.22`
> 宿主 CPU：Xeon E5-2680 v3（AVX2，无 AVX-512）
> 安装步骤见：[FreeBSD 15.1 工具链安装与本仓库测试记录](freebsd15-toolchain-and-test.md)

## 1. 总体结论

**本仓库可以在 FreeBSD 15.1 上完成构建和运行测试。** 当前可直接跨平台的测试面是两个部分：

| 测试项 | 结论 | 说明 |
|---|---|---|
| `avx512/`（clang） | ✅ 通过 | 动态/静态构建、指令生成检查通过；运行时因 CPU 无 AVX-512 按设计跳过 |
| `avx512/`（GCC） | ✅ 通过 | 动态/静态构建、指令生成检查通过；运行时同样跳过 |
| `docs/baremetal/` | ✅ 通过 | NASM + GCC + ld + objcopy + QEMU 全流程成功，程序输出正确 |
| 其他 macOS/Windows 示例 | ⚠️ 不适用 | 目标格式或系统调用 ABI 不是 FreeBSD，需另写 ELF64/FreeBSD 版本 |

没有出现构建失败或需要修改仓库源码的问题。唯一的环境问题是 Windows 打包产生的 CRLF，属于传输环节，不是代码问题。

## 2. 环境与工具链

```text
FreeBSD 15.1-RELEASE amd64
NASM 2.16.03
clang 19.1.7（base，cc）
GCC 14.2.0（ports）
GNU Make 4.4.1（gmake）
Bash 5.3.20
QEMU 11.1.2
```

`sudo` 已安装并配置给 `freebsd` 用户；root 公钥登录仅用于非交互执行。

## 3. AVX-512 运行结论

### 3.1 clang

```text
zmm 指令条数  : 30
VNNI 指令条数 : 1

build : Dec 10 2026 03:48:59
cpu   : avx512f=0 avx512_vnni=0
ref   : f32=-174.836975 i8=-767615
skip  : 当前 CPU 未暴露 AVX-512，运行检查跳过（编译本身已通过）
```

- `gmake -C avx512 CC=cc`：成功，生成 `avx512_demo` 和 `avx512_demo-static`。
- `gmake -C avx512 check`：成功，确认存在 512 位指令和 VNNI 指令。
- `./avx512/avx512_demo`：退出码 0，走 `skip` 分支。
- `./avx512/avx512_demo-static`：退出码 0。

### 3.2 GCC

```text
zmm 指令条数  : 20
VNNI 指令条数 : 1

build : Dec 10 2026 03:59:32
cpu   : avx512f=0 avx512_vnni=0
ref   : f32=-174.836975 i8=-767615
skip  : 当前 CPU 未暴露 AVX-512，运行检查跳过（编译本身已通过）
```

- `gmake -C avx512 CC=gcc`：成功，动态/静态版本均生成。
- 两个编译器的 `check` 都通过；clang 生成的 `zmm` 指令数比 GCC 多，但不影响正确性。
- 由于 VM 只暴露 AVX2，**AVX-512 数值路径没有在本机实际执行**；这是硬件限制，不是代码失败。要覆盖真实执行，需要支持 AVX-512 的宿主 CPU 或 CI runner。

## 4. 裸机程序运行结论

`bash docs/baremetal/build.sh` 全流程成功：

```text
== Assemble bootstrap (start.asm) ==
== Compile C kernel (kernel.c) ==
== Link (link.ld) ==
== Convert to raw binary (QEMU -kernel wants a flat image) ==
== Run in QEMU; serial -> stdout (captured by tee) ==
...
== QEMU finished (rc=124; 124 = stopped by timeout, which is expected) ==
```

`docs/baremetal/serial.out` 中的实际程序输出：

```text
Hello from bare metal! (ASM bootstrap + C kernel, running in QEMU)
sum(1..100) = 5050
Bare-metal program finished.
```

- `nasm -felf32`：成功。
- `gcc -m32 -ffreestanding -nostdlib`：成功。
- `ld -m elf_i386`：成功；FreeBSD 15 base 的 LLD 也能处理该参数。
- `objcopy -O binary`：成功。
- `qemu-system-i386`：成功启动并运行内核，10 秒后被 `timeout` 正常终止（rc=124，脚本预期）。

## 5. 不适用于 FreeBSD 的示例

| 文件 | 原因 |
|---|---|
| `helloworld.asm` | macOS Mach-O + `_puts` |
| `hello.asm` | Win64 COFF + `link.exe` |
| `createfile.asm` | macOS `0x2000000 | syscall` 调用约定 |
| `test.sh` | Windows `nasm -fwin32` + `link /entry:main` |

这些文件保持原平台用途，不在本次 FreeBSD 测试范围内，也没有为了适配 FreeBSD 修改源码。

## 6. 遗留事项

1. **AVX-512 实跑**：当前硬件不支持，只有编译/代码生成验证；如需完整执行，应换支持 AVX-512 的机器。
2. **FreeBSD 原生 ELF64 示例**：仓库目前没有 FreeBSD 版 hello/文件操作示例，如需覆盖 FreeBSD syscall ABI，可后续新增。
3. **VM 凭据**：freebsd 账号口令和 sudo 口令未写入本文件；本机凭据仍放在 `r630-proxmox8` 的本地 `*.local.md` 中，不入 Git。
4. **CRLF**：Windows 上 `git archive` 需加 `-c core.autocrlf=false`，否则 `build.sh` 会因 CRLF 报错。
