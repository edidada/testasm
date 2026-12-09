# 调用约定：Win64 与 System V（AMD64）对照

同一颗 x86-64 CPU，Windows 与 Linux 用的是两套完全不同的函数调用约定。指令编码一模一样，但「参数放哪、谁保存寄存器、栈怎么摆」全变了——这是跨平台汇编最容易翻车的地方。

本文只讲 64 位（`x86-64`）下的两套 ABI：**Microsoft x64**（MinGW/MSVC 都用它）与 **System V AMD64 ABI**（Linux、WSL、macOS 都用它）。

## 1. 一张表看完

| 项目 | System V（Linux / WSL） | Microsoft x64（Windows / MinGW） |
|---|---|---|
| 整数/指针参数 | `rdi, rsi, rdx, rcx, r8, r9` | `rcx, rdx, r8, r9` |
| 浮点参数 | `xmm0–xmm7`（与整数寄存器独立分配） | `xmm0–xmm3`（**按位置**对应第 1–4 个参数） |
| 第 5 个及以后的参数 | 栈（`[rsp+8]` 起） | 栈（`[rsp+0x28]` 起，前 4 个槽是影子空间） |
| 整数返回值 | `rax`（128 位用 `rax:rdx`） | `rax`（128 位用 `rax:rdx`） |
| 浮点返回值 | `xmm0` | `xmm0` |
| 调用者保存（volatile） | `rax rcx rdx rsi rdi r8–r11`、全部 `xmm0–15` | `rax rcx rdx r8–r11`、`xmm0–5` |
| 被调用者保存（nonvolatile） | `rbx rbp r12–r15` | `rbx rbp rdi rsi r12–r15`、**`xmm6–xmm15`** |
| 调用时栈对齐 | 16 字节 | 16 字节 |
| 影子空间 | 无 | **32 字节**（`[rsp+8]`–`[rsp+0x27]`） |
| red zone | **128 字节**（`[rsp-128]`–`[rsp-1]` 可随意用） | 无 |
| 可变参数 | `al` = 用到的向量寄存器个数 | 前 4 个参数在 GP 与 XMM 槽各存一份 |
| 大结构体返回 | 隐藏指针传 `rdi`，返回 `rax` | 隐藏指针传 `rcx`，返回 `rax` |
| 异常展开信息 | `.eh_frame`（`.cfi_*`） | `.pdata` + `.xdata`（`.seh_*`） |

## 2. 参数分配规则

### System V：按“类别”独立编号

每个参数先分类（整数/指针 → INTEGER，`float`/`double` → SSE，超过 16 字节的结构体 → MEMORY），然后**两类各自从 0 开始占用寄存器**：

```c
void f(int a, double b, int c, double d, int e, int f6, int g);
//      rdi     xmm0     rsi      xmm1     rdx     rcx     r8
```

也就是说整数和浮点参数互不挤占，6 个整数 + 8 个浮点可以同时进寄存器。

### Win64：按“位置”固定分配

前 4 个参数位置（第 1–4 个）固定对应 `rcx/rdx/r8/r9` 与 `xmm0–3`；**类型只决定用 GP 还是 XMM，位置决定是哪个寄存器**：

```c
void f(int a, double b, int c, double d, int e, int f6);
//      rcx     xmm1     r8       xmm3    [rsp+0x28] [rsp+0x30]
```

注意 `b` 是第 2 个参数，所以进 `xmm1` 而不是 `xmm0`；第 5 个参数不管是什么类型，一律走栈。这就是「Win64 只给 4 个寄存器参数」的由来。

### 栈上参数的偏移

```
System V（入口时）                Win64（入口时）
[rsp]   返回地址                 [rsp]      返回地址
[rsp+8] 第 7 个参数              [rsp+8]    影子槽（rcx）
[rsp+0x10] 第 8 个参数           [rsp+0x10] 影子槽（rdx）
...                              [rsp+0x18] 影子槽（r8）
                                 [rsp+0x20] 影子槽（r9）
                                 [rsp+0x28] 第 5 个参数
                                 [rsp+0x30] 第 6 个参数
```

Win64 那 32 字节影子空间是**调用者必须预留**的：即使被调函数一个参数都没有，也要留出 `[rsp+8]`–`[rsp+0x27]`，被调函数可以往里写（调试、可变参数都用得上）。Linux 完全没有这个概念。

## 3. 同一函数的两种汇编写法

```asm
# long sum6(long, long, long, long, long, long)
# System V：rdi rsi rdx rcx r8 r9
        .globl  sum6
sum6:
        leaq    (%rdi,%rsi), %rax
        addq    %rdx, %rax
        addq    %rcx, %rax
        addq    %r8,  %rax
        addq    %r9,  %rax
        ret
```

```asm
# 同样的 C 函数，Win64：rcx rdx r8 r9 + 栈
        .globl  sum6
sum6:
        leaq    (%rcx,%rdx), %rax
        addq    %r8,  %rax
        addq    %r9,  %rax
        addq    0x28(%rsp), %rax     # 第 5 个参数
        addq    0x30(%rsp), %rax     # 第 6 个参数
        ret
```

同一个 C 原型，机器码只差在寄存器编号和取参偏移，语义完全不同。把 SysV 版本拿到 Windows 上跑，函数会拿 `rcx/rdx` 当参数——通常表现是“参数莫名其妙错位”或访问违例。

## 4. 从汇编调用 C 函数

SysV：调用前保证 `rsp % 16 == 0`，叶函数可以直接用 128 字节 red zone，不必调整 `rsp`。

```asm
leaf_sysv:                     # 入口 rsp % 16 == 8
        movq    -8(%rsp), %rax  # 直接用 red zone，安全
        ret
```

Win64：必须自己开影子空间，且总调整量要维持 16 字节对齐（入口是 `8 (mod 16)`，减 `0x28` 后正好对齐）：

```asm
caller_win64:
        subq    $0x28, %rsp        # 32 字节影子空间 + 8 字节对齐补偿
        movq    $1, %rcx
        movq    $2, %rdx
        call    target
        addq    $0x28, %rsp
        ret
```

如果还要保存 `xmm6–xmm15`，别忘了它们在 Win64 下是 nonvolatile——不改就等着回调链上翻车。

## 5. 结构体、浮点与可变参数

| 场景 | System V | Win64 |
|---|---|---|
| ≤ 16 字节结构体 | 拆成最多 2 个 eightbyte 进寄存器（INTEGER/SSE 组合） | 只有 1/2/4/8 字节按值进寄存器，其它尺寸一律按引用（调用者分配内存、传地址） |
| > 16 字节结构体 | 按引用（MEMORY 类，调用者分配，地址作为隐藏第一参数） | 按引用（同上） |
| 大结构体返回 | 隐藏指针放 `rdi`，`rax` 返回同一地址 | 隐藏指针放 `rcx`，`rax` 返回同一地址 |
| 可变参数 | `al` 必须写“用到的向量寄存器个数”，否则 `va_arg` 取浮点会错 | 无此寄存器；前 4 个参数在 GP 槽和 XMM 槽各放一份，`va_arg` 从影子空间读 |
| `__m256`/`__m512` 参数 | 走向量寄存器（AVX-512 用 `zmm0–7`），栈上传时需 32/64 字节对齐 | 超过 16 字节的向量类型按引用传递（不展开进寄存器） |

可变参数那条特别容易忽略：SysV 里 `printf("...%f", 1.0)` 之前编译器会生成 `movl $1, %al`；手写汇编调 `printf` 忘了写 `al`，浮点就会读出垃圾。

## 6. 寄存器保存责任（写汇编时必须背下来）

| 寄存器 | SysV | Win64 |
|---|---|---|
| `rax` | volatile | volatile |
| `rcx` | volatile | volatile |
| `rdx` | volatile | volatile |
| `rsi` | **volatile** | **nonvolatile** |
| `rdi` | **volatile** | **nonvolatile** |
| `r8`–`r11` | volatile | volatile |
| `rbx` | nonvolatile | nonvolatile |
| `rbp` | nonvolatile | nonvolatile |
| `r12`–`r15` | nonvolatile | nonvolatile |
| `rsp` | nonvolatile | nonvolatile |
| `xmm0`–`xmm5` | volatile | volatile |
| `xmm6`–`xmm15` | volatile | **nonvolatile** |
| `xmm16`–`xmm31` | volatile（AVX-512） | volatile（AVX-512，Win 只在 64 位可用） |
| `k0`–`k7` | volatile | volatile |

两个方向的坑都存在：

- 你在 Linux 上习惯把 `rsi/rdi` 当草稿纸，搬到 Win64 就破坏了调用者的数据。
- 你在 Windows 上习惯不保存 `xmm6–xmm15`，搬到 Linux 反而没事（那里本来就 volatile），但代码在 Windows 上会悄悄改坏浮点中间结果。

## 7. red zone vs shadow space

- **SysV red zone**：`rsp` 以下 128 字节属于当前函数，信号处理函数保证不踩。因此叶子函数可以 `movq %rax, -16(%rsp)` 而不调整栈，省两条指令。
- **Win64 没有 red zone**：`rsp` 以下内存随时可能被中断/异常/调试器写入。任何“临时存放”都必须先 `sub rsp, N`，并且 `N` 要保证 16 字节对齐。
- **影子空间是强制的**：即便被调函数不用，调用者也必须留，因为被调函数有权往里写（例如把 `rcx` 溢出到 `[rsp+8]`）。省掉它，被调函数一写就踩到你的局部变量。

## 8. 与异常/调试的关系

- Linux：`.eh_frame` + `.cfi_startproc/.cfi_def_cfa_offset` 描述栈帧，`gdb` 回溯、C++ 异常展开都靠它。手写汇编不写 `.cfi_*`，回溯会断在函数边界。
- Windows：`.pdata`（`RUNTIME_FUNCTION` 表）+ `.xdata`（`UNWIND_INFO`），由 `.seh_proc/.seh_pushreg/.seh_setframe/.seh_endprologue/.seh_endproc` 生成。没有这些，异常穿过函数时系统直接终止进程。
- 所以「同一段汇编两份」不只是改寄存器：**展开伪指令也完全不同**，这部分详见 `docs/pe-coff-format.md`。

## 9. 怎么验证自己的假设

1. 用编译器生成汇编对照，最直接：

   ```bash
   gcc -O2 -S -fno-asynchronous-unwind-tables demo.c -o demo.s      # Linux
   gcc -O2 -S -fno-asynchronous-unwind-tables demo.c -o demo-win.s  # MinGW
   ```

   同一个函数的序言、参数搬运、返回值处理会明显不同：Linux 侧是 `mov %edi,%eax`，Windows 侧是 `mov %ecx,%eax`。

2. 看序言判断 ABI：`sub rsp, 0x28` 几乎是 Win64 的签名；`push rbp; mov rbp,rsp` 在两边都可能出现，不能作为判据。

3. 交叉验证寄存器：反汇编里出现 `rcx` 作为第一个参数、`rdi` 被当临时寄存器，基本就是 Win64 代码。

## 10. 跨平台写汇编的建议

1. 用 `.S`（大写）交给 gcc 预处理，用 `#ifdef _WIN32` / `#ifdef __linux__` 切换参数寄存器和伪指令。
2. 参数搬运、返回值、序言这些**不要试图共用**，直接分两套宏或两套标签更省事。
3. 只共享「纯计算」的函数体：入参已经搬到统一的内部寄存器（比如全部搬到 `r8–r11`）之后再调用公共实现。
4. 结构体传参尽量避开 ABI 差异区：统一改成传指针，两边规则就一致了。
5. 需要跨平台异常/回溯时，两套展开伪指令都要写，别只写一边。

## 参考

- Microsoft x64 calling convention：https://learn.microsoft.com/en-us/cpp/build/x64-calling-convention
- Microsoft x64 software conventions（寄存器保存规则）：https://learn.microsoft.com/en-us/cpp/build/x64-software-conventions
- System V AMD64 ABI（Processor Supplement）：https://cs61.seas.harvard.edu/site/pdf/x86-64-abi-20210928.pdf
- 本文相关的实测记录：`docs/mingw-vs-wsl-as-att.md`（AT&T 语法与编码对比）、`docs/pe-coff-format.md`（PE/COFF 与展开表结构）
