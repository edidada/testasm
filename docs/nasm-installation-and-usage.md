# NASM 介绍与本机安装情况

> 采集时间：2026-12-10。安装信息来自本机实测（`nasm -v`、`where nasm`、安装目录清单）。

## 1. NASM 是什么

NASM（Netwide Assembler）是开源的 x86 / x86-64 汇编器，特点：

- **Intel 语法**：`mov rax, rbx`（目标在前、源在后），与 GAS 的 AT&T 语法 `movq %rbx, %rax` 相反
- **跨目标格式**：通过 `-f` 输出 COFF（Win32/Win64）、Mach-O（macOS）、ELF（Linux/裸机）、纯二进制（`-fbin`）等
- **跨平台**：同一份 `.asm` 源文件可在不同主机上汇编，只要选对 `-f` 目标和链接器
- **不依赖 MASM 语法糖**：`section .text`、`global`、`extern` 显式声明，没有 `assume` / `offset` / `PTR` 等 MASM 写法

配套工具：

- `nasm.exe`：汇编器
- `ndisasm.exe`：反汇编器（按固定位宽反汇编二进制）
- `nasmdoc.pdf`：离线手册

## 2. 本机安装情况（实测）

| 项目 | 实测值 |
|---|---|
| 安装目录 | `C:\Program Files\NASM` |
| 主程序 | `C:\Program Files\NASM\nasm.exe`（1,955,840 字节，2025-10-11） |
| 版本 | **NASM version 3.01 compiled on Oct 10 2025** |
| PATH | 已在 PATH 中；`where nasm` 返回上面路径 |
| Git Bash 路径 | `/c/Program Files/NASM/nasm` |
| 辅助工具 | `ndisasm.exe`、`nasmdoc.pdf`、`LICENSE`、`Uninstall.exe`、`VSrules`、`nasmpath.bat` |

验证命令与输出：

```bash
$ where nasm
C:\Program Files\NASM\nasm.exe

$ nasm -v
NASM version 3.01 compiled on Oct 10 2025
```

说明：

- 版本以 `nasm -v` 为准；Windows 文件属性里的「文件版本」显示为 `0.0.0.0`，不可靠
- `nasmpath.bat` 内容是 `@set path=C:\Program Files\NASM;%path%`，用于手工把 NASM 加入 PATH
- 安装目录里没有记录 MSI 安装源；如需升级，从 nasm.us 下载 Windows 安装包覆盖安装即可

## 3. 本仓库里的 NASM 用法

当前 `baremetal` 分支：

| 源文件 | `-f` 目标 | 平台 | 构建方式 |
|---|---|---|---|
| `hello.asm` | `-fwin64` | Windows x64 | `nasm -fwin64 hello.asm && gcc hello.obj`，调用 `puts`，需预留 32 字节 shadow space |
| `helloworld.asm` | `-fmacho64` | macOS x86_64 | `nasm -fmacho64 helloworld.asm -o helloworld.o && gcc helloworld.o -o helloworld`，符号 `_main` / `_puts` |
| `createfile.asm` | `-fmacho64` | macOS x86_64 | 同上；直接用 BSD syscall（`0x2000000 \| n`），不依赖 libc |
| `docs/baremetal/start.asm` | `-felf32` | i386 裸机 | `nasm -felf32 start.asm -o start.o`，32 位 Multiboot 引导代码 |

其他分支的同名文件是平台变体：`master` 分支用 `-fwin32` + MSVC `link`，`linux` 分支用 `-felf64` + `gcc -no-pie`。

常用输出格式速查：

| `-f` 参数 | 目标格式 | 典型扩展名 |
|---|---|---|
| `win32` / `win64` | COFF（MSVC / MinGW 可链接） | `.obj` |
| `macho64` / `macho32` | macOS Mach-O | `.o` |
| `elf32` / `elf64` | Linux / 裸机 ELF | `.o` |
| `bin` | 纯二进制（引导扇区、flat image） | `.bin` / `.com` |

## 4. 常用命令

```bash
nasm -v                                  # 版本
nasm -h                                  # 完整帮助
nasm -f help                             # 列出支持的输出格式
nasm -fwin64 hello.asm -o hello.obj      # 汇编
nasm -fwin64 -l hello.lst hello.asm      # 生成列表文件（调试用）
ndisasm -b 64 hello.obj | head -20       # 反汇编核对生成结果
```

本仓库的三个 CI 工作流分别用 `-fwin32`（`master`）、`-fmacho64`（`mac`）、`-felf32`（`baremetal`）验证这些格式。

## 5. 常见坑

1. **语法差异**：NASM 不写 `assume cs:code`；段地址用 `mov ax, data`，标号访问用 `mov rcx, message`（地址）而不是 MASM 的 `offset`
2. **符号前缀**：Mach-O 的 C 符号前加下划线（`_main`、`_puts`）；ELF/COFF 不加
3. **调用约定**：
   - Win64：rcx/rdx/r8/r9 传参 + 32 字节 shadow space（`hello.asm` 的 `sub rsp, 28h`）
   - System V（Linux/macOS）：rdi/rsi/rdx/rcx/r8/r9，调用前 rsp 16 字节对齐
   - 直接 syscall：macOS 是 `0x2000000 | n`，Linux x86-64 是 `n`（`rax`）
4. **链接细节**：Linux 下链接汇编目标要 `-no-pie`，否则 relocation 报错；裸机 Multiboot 头必须落在文件低偏移（见 `docs/baremetal/link.ld`）
5. **文件扩展名**：`nasm -fwin64 hello.asm` 默认输出 `hello.obj`；`-fmacho64`/`-felf32` 默认输出 `.o`，建议显式 `-o`

## 6. 参考

- 本地手册：`C:\Program Files\NASM\nasmdoc.pdf`
- 官网文档：<https://www.nasm.us/doc/>
- 本仓库：`hello.asm`、`helloworld.asm`、`createfile.asm`、`docs/baremetal/start.asm`、`.github/workflows/*.yml`
