# x86-64 寄存器总览（本机实测环境）

## 1. 本机 CPU 型号与参数

| 项目 | 值 | 来源 |
|---|---|---|
| 型号 | AMD Ryzen 7 8845H w/ Radeon 780M Graphics | `Win32_Processor.Name` |
| 微架构 | Zen 4（Hawk Point），AMD64 Family 25 Model 117 Stepping 2 | `Win32_Processor.Description` |
| 核心 / 线程 | 8 核 16 线程（SMT 开启，1 核 2 线程） | `Win32_Processor` / `lscpu` |
| 标称主频 | 3.8 GHz（`MaxClockSpeed` 3801 MHz，BCLK 100 MHz） | `Win32_Processor` |
| L1 数据 / 指令缓存 | 256 KiB / 256 KiB（8 个实例，每核 32 KiB + 32 KiB） | `lscpu` |
| L2 缓存 | 8 MiB（每核 1 MiB） | `lscpu` / `L2CacheSize 8192` |
| L3 缓存 | 16 MiB（单 CCD 共享） | `lscpu` / `L3CacheSize 16384` |
| 封装 / 插槽 | FP8（BGA，移动端） | `Win32_Processor.SocketDesignation` |
| 地址位宽 | 物理 48 位 / 虚拟 48 位 | `lscpu` |
| 虚拟化 | AMD-V（SVM）开启，运行在 Hyper-V（WSL2）之下 | `lscpu` |
| NUMA | 单节点（node0，CPU 0–15） | `lscpu` |
| 核显 | Radeon 780M（RDNA 3，12 CU） | 型号名称 |
| 操作系统 | Windows 11 + WSL2（Ubuntu 24.04.1 LTS） | `lsb_release` |

指令集支持（`/proc/cpuinfo` flags + CPUID 探测，均在本机实测）：

- 基础：SSE、SSE2、SSE3、SSSE3、SSE4.1、SSE4.2、SSE4a、AES、PCLMULQDQ、SHA-NI、POPCNT
- 256 位：AVX、AVX2、FMA3、F16C、BMI1、BMI2、MOVBE、ADX、GFNI、VAES、VPCLMULQDQ
- 512 位：AVX512F、AVX512DQ、AVX512BW、AVX512VL、AVX512CD、AVX512IFMA、AVX512VBMI、AVX512_VBMI2、AVX512_VNNI、AVX512_BITALG、AVX512_VPOPCNTDQ、AVX512_BF16
- 其他：ABM、TBM 之外的位操作扩展（LZCNT）、RDRAND、RDSEED、FSRM、CLZERO、XSAVE 系列

说明：Zen 4 的 AVX-512 以 256 位数据通路双发射实现，吞吐接近 AVX2，但指令条数减半，前端压力更小。本机 **不支持** AMX，因此没有 `tmm` 平铺寄存器；`VPDPBSSD` 属于 AVX-VNNI-INT8 扩展，本机执行会 `#UD`，只能用经典 `VPDPBUSD`/`VPDPWSSD`。

---

## 2. 通用寄存器（16 个，每个都有 64/32/16/8 位别名）

| 64 位 | 32 位 | 16 位 | 8 位 | 常见用途 |
|---|---|---|---|---|
| rax | eax | ax | al/ah | 返回值、累加、`mul/div` 隐式操作数 |
| rbx | ebx | bx | bl/bh | 被调用者保存的通用寄存器 |
| rcx | ecx | cx | cl/ch | 第 4 参数、移位计数、循环计数 |
| rdx | edx | dx | dl/dh | 第 3 参数、`rdx:rax` 乘除 |
| rsi | esi | si | sil | 第 2 参数、字符串源 |
| rdi | edi | di | dil | 第 1 参数、字符串目的 |
| rbp | ebp | bp | bpl | 帧指针（`-O2` 后常被释放为通用） |
| rsp | esp | sp | spl | 栈顶指针 |
| r8–r15 | r8d–r15d | r8w–r15w | r8b–r15b | r8/r9 传第 5/6 参数，r10/r11 暂存 |

注意：`sil/dil/bpl/spl` 需要 REX 前缀，用了 REX 后 `ah/bh/ch/dh` 就不能访问；写 32 位通用寄存器会自动把高 32 位清零。

## 3. 其余寄存器组

| 类别 | 数量 | 名称与说明 |
|---|---|---|
| 指令指针 | 1 | `rip`（低 32 位可读作 `eip`），相对寻址的基准 |
| 标志 | 1 | `rflags`（低 32 位就是 EFLAGS：CF/PF/AF/ZF/SF/TF/IF/DF/OF、IOPL、NT、RF、VM、AC、VIF、VIP、ID） |
| 段寄存器 | 6 | `cs ds ss es fs gs`；64 位模式下 cs/ds/es/ss 基址强制为 0，只有 fs/gs 通过 MSR（`IA32_FS_BASE`/`IA32_GS_BASE`）承载 TLS 基址 |
| x87 FPU | 8 + 6 | `st0–st7`（80 位），加上 `fcw` 控制字、`fsw` 状态字、`ftw` tag、`fip/fdp/fop` |
| MMX | 8 | `mm0–mm7`，与 x87 的 `st0–st7` 物理上是同一批寄存器 |
| 向量 | 32 | `zmm0–zmm31`；低 256 位是 `ymm0–ymm31`，低 128 位是 `xmm0–xmm31`。32 位模式下只有 xmm0–15，`zmm16–31` 只在 64 位模式可用 |
| SIMD 控制 | 1 | `mxcsr`（舍入模式、异常掩码、FTZ/DAZ 等） |
| 掩码 | 8 | `k0–k7`，64 位，AVX-512 的写掩码/谓词寄存器；`k0` 只能当源，不能当掩码目标 |
| 控制/调试 | 5 + 8 | `cr0–cr4`、`cr8`（TPR），`dr0–dr7` |
| 描述符表 | 4 | `gdtr idtr ldtr tr`（base + limit 的隐藏部分） |
| 特殊 MSR | 若干 | `IA32_EFER`、`XCR0`（控制 YMM/ZMM/opmask 状态使能）、`PKRU`（保护键）、`TSC`、`APIC_BASE` 等 |

## 4. rsp / rbp 与调用约定

- System V AMD64 ABI 要求 `call` 时 `rsp` 16 字节对齐，函数入口是「16n + 8」（返回地址已入栈）。
- 被调用者保存（callee-saved）：`rbx`、`rbp`、`r12–r15`、`rsp`。
- 调用者保存（caller-saved）：`rax`、`rcx`、`rdx`、`rsi`、`rdi`、`r8–r11`，以及全部 `xmm/ymm/zmm` 和 `k0–k7`。
- 传参顺序：`rdi, rsi, rdx, rcx, r8, r9`，之后走栈；浮点/向量参数走 `xmm0–xmm7`。

## 5. 官方文档

- AMD《AMD64 Architecture Programmer's Manual, Volume 1: Application Programming》(Pub 24592)：第 3 章 General-Purpose Programming 讲通用寄存器、RFLAGS、RIP 和 REX 前缀（RFLAGS 图 3-3、REX 在 3.5.2），第 6 章讲 x87 寄存器。
  - https://docs.amd.com/api/khub/documents/OdDzCKsU4uf~KbI1htdPvA/content
- 同系列 Volume 2: System Programming (24593)：CR/DR、GDTR/IDTR、MSR。
- 同系列 Volume 4：新增 §4.13 “AVX512 Programming”，定义 ZMM 寄存器、EVEX 前缀和 `k0–k7` 掩码寄存器。
- Intel《64 and IA-32 Architectures Software Developer's Manual》Volume 1：§3.4 Basic Program Execution Registers（3.4.1 通用寄存器、3.4.2 段寄存器、3.4.3 EFLAGS）、§3.5 Instruction Pointer；AVX-512 的 zmm/k 在 Vol 1 的 AVX-512 编程章节，编码细节看 Vol 2。
  - https://www.intel.com/content/www/us/en/developer/articles/technical/intel-sdm.html
- System V AMD64 ABI（Processor Supplement，寄存器用途与保存规则）。
  - https://cs61.seas.harvard.edu/site/pdf/x86-64-abi-20210928.pdf

## 6. 本机自查

```bash
gdb -q ./a.out
(gdb) info registers          # GPR / RIP / EFLAGS / xmm
(gdb) info all-registers      # 连 zmm0–31、k0–k7、mxcsr 一起打印
```

CPU 特性自查（WSL/Linux 侧）：

```bash
lscpu | grep -E 'Model name|Flags' | head -2
grep -o 'avx512[a-z_0-9]*' /proc/cpuinfo | sort -u
```
