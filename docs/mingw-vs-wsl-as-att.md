# MinGW 与 WSL 的 GNU as：AT&T 汇编到底一不一样（本机实测）

## 结论先说

- **语法层一样**：同一份 AT&T 源文件、同样的助记符与操作数顺序，两边的 `as` 都能汇编（前提是避开 ELF 专有伪指令）。
- **机器码层完全一样**：同一条指令在两边编出来的字节序列逐字节相同，因为 x86-64 只有一种编码。
- **目标文件层不一样**：Windows 侧是 PE/COFF（`pe-x86-64`），WSL 侧是 ELF64（`elf64-x86-64`），由此带来伪指令、重定位类型、符号表、段填充的差异。
- **调用约定层不一样**：Win64 ABI 与 System V ABI 的参数寄存器、shadow space、red zone、callee-saved 全都不同。所以「同一段汇编能汇编」不等于「能直接拿到另一个平台用」。

一句话：**汇编语言是同一套，汇编出来的东西不是同一个东西。**

## 实测环境

| 项目 | Windows（MinGW-w64） | WSL（Ubuntu 24.04） |
|---|---|---|
| 工具链 | `D:\develops\tools\mingw64\bin` | `/usr/bin` |
| gcc | 15.2.0，target `x86_64-w64-mingw32` | 13.3.0，target `x86_64-linux-gnu` |
| as（binutils） | GNU assembler 2.46.0.20260210 | GNU assembler 2.42 |
| 目标格式 | PE/COFF（`pe-x86-64`） | ELF64（`elf64-x86-64`） |
| 硬件 | AMD Ryzen 7 8845H（同一台机器、同一颗 CPU） | 同一台机器 |

## 编码一致：同一份源码的实测字节

样本 `sample2.S`（无 ELF 专有伪指令）：

```asm
        .text
        .globl  sample_fn
sample_fn:
        movq    %rdi, %rax
        leaq    8(%rdi,%rsi,4), %rdx
        addl    %ecx, %eax
        vmovups (%rdi), %zmm2
        vfmadd231ps %zmm3, %zmm2, %zmm0
        vpdpbusd %zmm2, %zmm1, %zmm0
        vextractf32x8 $1, %zmm0, %ymm1
        ret
```

两边 `objdump -d` 的结果：

| 偏移 | 字节（两边完全相同） | 指令 |
|---|---|---|
| 0x00 | `48 89 f8` | `mov %rdi,%rax` |
| 0x03 | `48 8d 54 b7 08` | `lea 0x8(%rdi,%rsi,4),%rdx` |
| 0x08 | `01 c8` | `add %ecx,%eax` |
| 0x0a | `62 f1 7c 48 10 17` | `vmovups (%rdi),%zmm2` |
| 0x10 | `62 f2 6d 48 b8 c3` | `vfmadd231ps %zmm3,%zmm2,%zmm0` |
| 0x16 | `62 f2 75 48 50 c2` | `vpdpbusd %zmm2,%zmm1,%zmm0` |
| 0x1c | `62 f3 7d 48 1b c1 01` | `vextractf32x8 $0x1,%zmm0,%ymm1` |
| 0x23 | `c3` | `ret` |

唯一的差别在填充：MinGW 的 COFF 段会把函数尾补到 16 字节边界（`0x24` 起是一串 `90`，即 `nop`，补到 `0x30`）；ELF 这份样本没有补。

## 会报错的写法：ELF 专有伪指令

在 MinGW 侧直接 `as` 汇编下面这些会失败（实测输出原文）：

| 写法 | MinGW as 的反应 | 说明 |
|---|---|---|
| `.type foo, @function` | `Warning: .type pseudo-op used outside of .def/.endef: ignored.` + `Error: junk at end of line...` | `.type`/`.size` 是 ELF 概念，COFF 用 `.def foo` / `.endef` |
| `.section .note.GNU-stack,"",@progbits` | `Error: junk at end of line, first unrecognized character is '-'` | 不可执行栈标记是 ELF 专用，COFF 没有这个段 |
| `call printf@PLT` | 语法能过，但把 `@PLT` 当成**符号名的一部分**：重定位值是 `printf@PLT`，链接时报 `undefined reference to 'printf@PLT'` | 这是最容易中招的一条；Windows 侧应走 `__imp_printf` / `.refptr` |

顺带一句：`@GOTPCREL`、`@PLTOFF` 这类后缀同理，都是 ELF 的重定位后缀，COFF 下没有对应语义。

## 重定位类型不同

样本 `reloc.S`：

```asm
        call    ext_fn
        leaq    ext_data(%rip), %rax
        movq    ext_data(%rip), %rdx
```

| 偏移 | MinGW（COFF） | WSL（ELF64） |
|---|---|---|
| 0x01 | `IMAGE_REL_AMD64_REL32` | `R_X86_64_PLT32` |
| 0x08 | `IMAGE_REL_AMD64_REL32` | `R_X86_64_PC32` |
| 0x0f | `IMAGE_REL_AMD64_REL32` | `R_X86_64_PC32` |

COFF 把「调用」和「取地址」都归到 `REL32` 一类，靠链接器和导入库（`.refptr`/`__imp_`）去处理；ELF 则区分 PLT 与 PC 相对。这也是「同一份源码换个平台就链接不过」的常见原因。

## 符号层面的同与不同

- x86-64 两边符号名都**不加前导下划线**：`objdump -t` 里就是 `sample_fn`。加下划线是 32 位 MinGW（i386 PE）的事。
- ELF 符号表带类型信息（`g F .text ... sample_fn`），COFF 靠 `scl`/`ty` 字段（外部符号 `scl 2`）。
- 导出/导入语义不同：ELF 用 `.globl` + 动态符号表，Windows 需要 `.def` 文件或 dllexport 才能从 DLL 导出。

## 真正影响「能不能用」的是 ABI

同一颗 CPU、同一段指令，两套调用约定完全不一样：

| 项目 | System V（WSL/Linux） | Win64（MinGW） |
|---|---|---|
| 整数参数 | rdi, rsi, rdx, rcx, r8, r9 | rcx, rdx, r8, r9 |
| 浮点参数 | xmm0–xmm7 | xmm0–xmm3 |
| 返回值 | rax / xmm0 | rax / xmm0 |
| 被调用者保存 | rbx, rbp, r12–r15, rsp | rbx, rbp, rdi, rsi, r12–r15, rsp，**还有 xmm6–xmm15** |
| 调用时栈 | 16 字节对齐，无影子空间 | 16 字节对齐 + **32 字节 shadow space**（`[rsp+8]` 起） |
| 叶函数可用空间 | **128 字节 red zone**（rsp 之下可随便用） | **没有 red zone**，rsp 之下的区域随时可能被信号/中断覆盖 |
| 可变参数 | `al` 传向量寄存器个数 | 同一参数在 GP 和 XMM 槽各存一份 |

实际后果：你在 WSL 里写的 `movq %rdi, %rax` 到了 Windows 侧就要换成 `movq %rcx, %rax`；用 red zone 存临时值的叶子函数在 Windows 上会被信号打爆；不保留 `rdi/rsi/xmm6-15` 会破坏调用者的数据。

## 一份文件两边都能汇编的写法（已实测）

用 `.S`（大写）+ gcc 驱动，让 C 预处理器按目标平台给宏：

```asm
        .text
        .globl  guarded
#ifdef __ELF__
        .type   guarded, @function
#endif
guarded:
        vpdpbusd %zmm2, %zmm1, %zmm0
        vfmadd231ps %zmm3, %zmm2, %zmm0
        ret
#ifdef __ELF__
        .size   guarded, .-guarded
        .section .note.GNU-stack,"",@progbits
#endif
```

实测结果：

- MinGW：`gcc -c guarded.S -o g-win.o` 成功，`objdump -d` 得到 `62 f2 75 48 50 c2` / `62 f2 6d 48 b8 c3`
- WSL：`gcc -c guarded.S -o g-lin.o` 成功，字节完全相同

注意：宏只在 `.S` + gcc（走 cpp）时生效；直接 `as file.S` 不过预处理器，`#ifdef` 会原样留在源码里报错。纯 `as` 场景只能用 GAS 自己的 `.ifdef`，但它读不到平台宏，得自己 `-defsym` 传入。

## 本仓库现状

`avx512/dot_asm.S` 用了 `.type` / `.size` / `.section .note.GNU-stack`，在 MinGW 下直接汇编会失败（实测报错）：

```
avx512\dot_asm.S:17: Warning: .type pseudo-op used outside of .def/.endef: ignored.
avx512\dot_asm.S:17: Error: junk at end of line, first unrecognized character is `d'
```

也就是说这份文件目前只服务 Linux/ELF 目标。要在 Windows 上编译同一份源码，需要按上面的 `#ifdef __ELF__` 加守卫，并把 Linux 的 SysV 调用约定改为 Win64（至少改参数寄存器与 shadow space）。

## 复现命令

Windows（PowerShell）：

```powershell
cd $env:TEMP\as-compare
as sample2.S -o sample-win.o
objdump -d sample-win.o
objdump -r reloc-win.o
objdump -t sample-win.o
```

WSL：

```bash
cd /mnt/c/Users/wdidada/AppData/Local/Temp/as-compare
as sample2.S -o sample-lin.o
objdump -d sample-lin.o
objdump -r reloc-lin.o
objdump -t sample-lin.o
```

对比要点就三个：`objdump -d` 比字节、`objdump -r` 比重定位、`objdump -t` 比符号。

## 参考

- GNU as 手册（伪指令分 ELF/COFF 章节）：https://sourceware.org/binutils/docs/as/
- GNU ld 手册（PE/COFF 与 ELF 的重定位差异）：https://sourceware.org/binutils/docs/ld/
- Microsoft x64 calling convention：https://learn.microsoft.com/en-us/cpp/build/x64-calling-convention
- System V AMD64 ABI：https://cs61.seas.harvard.edu/site/pdf/x86-64-abi-20210928.pdf
