# 本机与 GitHub Actions Runner：硬件 / 寄存器对照

> 采集时间：2026-12-09。数据来源：本机 Windows CIM + WSL2 `lscpu`、GitHub 官方文档、本仓库真实 CI 日志。
> 配套阅读：[x86-64-registers.md](x86-64-registers.md)（寄存器详解）、[裸机程序.txt](裸机程序.txt)（层次模型）。

## 1. 本机硬件（实测）

| 项目 | 实测值 | 来源 |
|---|---|---|
| CPU | AMD Ryzen 7 8845H w/ Radeon 780M Graphics | `Win32_Processor.Name` / WSL `lscpu` |
| 微架构 | Zen 4（Hawk Point），Family 25 Model 117 Stepping 2 | `Win32_Processor.Description` |
| 核心 / 线程 | 8 核 16 线程；WSL2 里看到 16 个逻辑 CPU | `NumberOfCores` / `nproc` |
| 最高频率 | 3801 MHz（标称 3.8 GHz） | `MaxClockSpeed` |
| 缓存 | L1D 32 KiB + L1I 32 KiB / 核；L2 8 MiB（1 MiB/核）；L3 16 MiB | `lscpu` / CIM |
| 封装 | FP8（BGA，移动端） | `SocketDesignation` |
| 内存 | 29,860,155,392 B ≈ 27.8 GiB | `Win32_ComputerSystem.TotalPhysicalMemory` |
| 机器 / 系统 | Lenovo 21LF；Windows 11 专业版 10.0.26300 | `Win32_ComputerSystem` / `Win32_OperatingSystem` |
| 虚拟化 | AMD-V 开启，运行在 Hyper-V / WSL2 之上 | CIM `VirtualizationFirmwareEnabled` + `lscpu` |
| 地址宽度 | 物理 48 位 / 虚拟 48 位 | `lscpu` |

**指令集实测（WSL `/proc/cpuinfo` flags）**：

- 基础：SSE / SSE2 / SSE3 / SSSE3 / SSE4.1 / SSE4.2 / SSE4a、AES、PCLMULQDQ、SHA-NI、POPCNT
- 256 位：AVX、AVX2、FMA3、F16C、BMI1/2、MOVBE、ADX、GFNI、VAES、VPCLMULQDQ
- 512 位：`avx512f avx512dq avx512bw avx512vl avx512cd avx512ifma avx512vbmi avx512_vbmi2 avx512_vnni avx512_bitalg avx512_vpopcntdq avx512_bf16`
- **不支持** AMX（无 `tmm` 寄存器）；**不支持** AVX-VNNI-INT8（`vpdpbssd` 会 `#UD`），所以 `avx512/dot_asm.S` 使用经典 `vpdpbusd`

> Zen 4 的 AVX-512 是 **256 位数据通路双发射**：指令条数减半、前端压力更小，但吞吐接近 AVX2，不要按「512 位 = 2 倍于 AVX2」估性能。

## 2. 本机寄存器总览

x86-64 程序员可见的主要寄存器组（完整表见 `x86-64-registers.md`）：

| 类别 | 数量 | 名称 | 本机可用性 |
|---|---|---|---|
| 通用寄存器 | 16 | `rax … r15`（含 `eax/ax/al` 等别名） | 全部可用 |
| 指令指针 / 标志 | 1 + 1 | `rip`、`rflags` | 可用 |
| 段寄存器 | 6 | `cs ds ss es fs gs` | 64 位下 cs/ds/es/ss 基址为 0，fs/gs 承载 TLS |
| SSE / AVX | 16 | `xmm0–15` / `ymm0–15` | 可用（AVX2 + FMA3） |
| AVX-512 向量 | 32 | `zmm0–31`（低 256 位 `ymm`，低 128 位 `xmm`） | **可用**；`zmm16–31` 仅 64 位模式可寻址 |
| AVX-512 掩码 | 8 | `k0–k7` | **可用**；`k0` 只能作源，不能作掩码目标 |
| SIMD 控制 | 1 | `mxcsr` | 可用（舍入模式、FTZ/DAZ 等） |
| 控制 / 调试 | 5 + 8 | `cr0–cr4`、`cr8`、`dr0–dr7` | 仅特权级可用 |
| 描述符表 / MSR | 若干 | `gdtr idtr ldtr tr`、`IA32_EFER`、`XCR0`、`TSC` 等 | 系统编程用 |

**调用约定速记（System V AMD64，Linux/macOS）**：

- 参数：`rdi, rsi, rdx, rcx, r8, r9`，浮点/向量走 `xmm0–7`；返回值 `rax`（浮点 `xmm0`）
- 被调用者保存：`rbx, rbp, r12–r15`；调用者保存：`rax, rcx, rdx, rsi, rdi, r8–r11` 及所有向量/`k` 寄存器
- `call` 前 `rsp` 必须 16 字节对齐
- Windows x64 不同：前四个整型参数是 `rcx, rdx, r8, r9`，且调用者必须预留 32 字节 shadow space（`hello.asm` 里的 `sub rsp, 28h`）

## 3. GitHub Actions Runner 硬件

GitHub 官方规格（[GitHub-hosted runners reference](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)）：

| 标签 | 架构 | 公开仓库 | 私有仓库 | SSD | 说明 |
|---|---|---|---|---|---|
| `ubuntu-latest`（当前解析到 26.04） | x64 | 4 vCPU / 16 GB | 2 vCPU / 8 GB | 14 GB | Linux，Azure VM |
| `windows-latest` / `windows-2022` | x64 | 4 vCPU / 16 GB | 2 vCPU / 8 GB | 14 GB | Windows Server，Azure VM |
| `macos-15-intel` | Intel x64 | 4 vCPU / 14 GB | 4 vCPU / 14 GB | 14 GB | 本仓库 `mac` 分支在用 |
| `macos-latest` / `macos-15` | arm64 | 3 vCPU（M1）/ 7 GB | 同左 | 14 GB | Apple Silicon |
| `ubuntu-slim` | x64 | 1 vCPU / 5 GB | 1 vCPU / 5 GB | 14 GB | 共享 VM 上的容器 |

注意：

- `*-latest` 是「GitHub 最新稳定镜像」，不等于厂商最新系统；`ubuntu-latest` 已在 2026-10 ~ 11 迁移到 26.04
- **GitHub 不公布 Linux/Windows runner 的具体 CPU 型号**，同一标签可能被调度到不同代次的云 CPU；因此 AVX-512 不能当作 SLA
- 每次 job 都是全新 VM；macOS runner 高峰期可能排队（本仓库 2026-10-26 一次 `macos-13` 运行排队 27 分钟，因此换成了 `macos-15-intel`）

### 本仓库 CI 的实测数据

| 平台 | 工作流 / 运行 ID | 实测环境 |
|---|---|---|
| Ubuntu | `avx512` / 48081810496（2026-12-08） | `ubuntu-26.04` 镜像 20261129.15.1，Azure westus3；`lscpu` 显示 **AuthenticAMD AMD EPYC 9V74 80-Core Processor**，flags 含 `avx512f dq bw vl cd ifma vbmi vbmi2 vnni bitalg vpopcntdq bf16`。`objdump` 校验 zmm 指令 20 条、`vpdpbusd` 1 条；程序输出 `RESULT: OK`，1M float 点积 21 轮：scalar 18.94 ms / intrinsics 1.89 ms / asm 1.85 ms（约 10 倍） |
| Windows | `build` / 40326608262（2026-10-26） | `windows-2022` 镜像 20261022.344.1，Windows Server 2022；MSVC 14.44.35207（VS 2022 Enterprise），Windows SDK 10.0.26100.0；`msvc-dev-cmd` 设 `arch: x86`，编译的是 **32 位 win32** 目标 |
| macOS | `build` / 40328916536（2026-10-26） | `macos-15-intel` 标签，macOS 15.7.9（24G830），镜像 20260824.0482.1；NASM `-fmacho64` 生成的 x86-64 目标能与系统 `gcc` 正常链接并运行 |

> 结论：本仓库的 `avx512` 流水线在观测到的 Ubuntu runner 上确实跑到了 AVX-512（EPYC 9V74 支持完整 AVX-512），但这属于「实测」而非「保证」——`main.c` 里的 CPUID 运行时探测和 `make check` 的 objdump 静态校验缺一不可。

## 4. 各环境的寄存器差异

| 环境 | 位宽 / ISA | 通用寄存器 | 向量 / 掩码寄存器 | 对本仓库的影响 |
|---|---|---|---|---|
| 本机 Windows + WSL2 | x86-64 | `rax–r15` | `xmm/ymm0–15`、`zmm0–31`、`k0–7` | 可直接运行 `avx512_demo`，跑满 VNNI 用例 |
| Ubuntu runner | x86-64 | `rax–r15` | 实测支持完整 AVX-512（zmm + k） | `dot_asm.S` 正常执行；换 runner 可能只剩 AVX2，需运行时探测 |
| macOS Intel runner | x86-64 | `rax–r15` | SSE/AVX2 可用；**不要假设 AVX-512** | `helloworld.asm` / `createfile.asm` 用 `-fmacho64`，符号前缀 `_`，SysV 调用约定 |
| macOS Apple Silicon runner | arm64 | `x0–x30` + `sp/zr` | NEON `v0–v31`，**没有 zmm/k/xmm** | 本仓库 NASM x86-64 代码无法在这里链接；需另写 AArch64 汇编 |
| Windows Server runner（x64） | x86-64 / x86 子目标 | `rax–r15` 或 32 位 `eax–edi` | x64 下 `xmm0–15`；`hello.asm` 为 32 位 | Win64 调用约定（shadow space）；32 位 win32 版本用 `kernel32.lib` |
| QEMU 裸机（baremetal） | i386 保护模式 | `eax–edi`、`esp/ebp` | 默认无 SIMD | `start.asm` 只设栈并 `call kernel_main`；C 代码直接 `inb/outb` 操作 COM1 |

**可移植性规则**：

1. 写 x86-64 SIMD 前先 CPUID 探测；`__builtin_cpu_supports("avx512f")` 或 `cpuid leaf 7 subleaf 0 ECX[11]`（VNNI）
2. 驱动文件（`main.c`）不要带 `-mavx512*`，否则无 AVX-512 的机器会在探测前 SIGILL
3. 区分指令扩展：`vpdpbusd` 属经典 AVX512_VNNI；`vpdpbssd` 属 AVX-VNNI-INT8，Zen 4 上 `#UD`
4. 跨平台汇编要处理 ABI 差异：SysV 用 `rdi/rsi`，Win64 用 `rcx/rdx` + shadow space，Mach-O 符号加下划线

## 5. 自查命令速查

```bash
# 本机 Windows（PowerShell）
Get-CimInstance Win32_Processor | Select-Object Name,Number*Cores,MaxClockSpeed
Get-CimInstance Win32_ComputerSystem | Select-Object TotalPhysicalMemory

# 本机 WSL2 / Ubuntu runner
lscpu | grep -E 'Model name|Vendor ID|Flags' | head -3
grep -o 'avx512[a-z_0-9]*' /proc/cpuinfo | sort -u
objdump -d avx512/avx512_demo | grep -c zmm      # 静态确认生成了 512 位指令

# macOS runner
uname -m                                        # x86_64 或 arm64
sysctl -n machdep.cpu.brand_string               # Intel 型号
sysctl -n hw.optional.avx512f 2>/dev/null || true

# Windows runner（PowerShell 步骤）
(Get-CimInstance Win32_Processor).Name
```

## 6. 参考

- [GitHub-hosted runners reference](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)
- [actions/runner-images 镜像清单](https://github.com/actions/runner-images)
- [AMD64 Architecture Programmer's Manual](https://docs.amd.com/api/khub/documents/OdDzCKsU4uf~KbI1htdPvA/content)
- [Intel 64 and IA-32 Architectures SDM](https://www.intel.com/content/www/us/en/developer/articles/technical/intel-sdm.html)
- [System V AMD64 ABI](https://cs61.seas.harvard.edu/site/pdf/x86-64-abi-20210928.pdf)
- 本仓库 `.github/workflows/*.yml` 与 `docs/x86-64-registers.md`
