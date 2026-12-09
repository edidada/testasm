# `pe-x86-64`（PE/COFF）到底是什么

`objdump` 打在 MinGW 目标文件上时第一行就是它：

```
s2-win.o:     file format pe-x86-64
```

本文把这个字符串拆开讲清楚：它对应哪个格式、文件里长什么样、和 ELF 差在哪，全部用本机（`D:\develops\tools\mingw64`，binutils 2.46）实测输出为依据。

## 1. 三种 `file format` 的读法

| objdump 显示 | 含义 | 典型文件 |
|---|---|---|
| `pe-x86-64` | PE/COFF **目标文件**（可重定位，未链接） | MinGW 的 `.o`、MSVC 的 `.obj` |
| `pei-x86-64` | PE **映像**（Image，可执行/DLL，已链接） | `.exe`、`.dll` |
| `elf64-x86-64` | ELF64 目标文件或可执行 | Linux/WSL 的 `.o`、可执行文件 |

`pe` = Portable Executable，`x86-64` = 机器类型 `IMAGE_FILE_MACHINE_AMD64`（数值 `0x8664`）。`pei` 里的 `i` 就是 “image”，表示这份文件可以直接被 Windows 加载器映射进内存。

## 2. 名词关系：COFF、PE、PE32+

- **COFF**（Common Object File Format）原本是 Unix 的目标文件格式，微软拿去改成了自己的版本。
- **PE/COFF** 是微软这套的总称：目标文件（`.obj`/`.o`）、可执行文件（`.exe`）、动态库（`.dll`）、甚至 `.pdb` 调试信息都以它为基础。
- **PE32+** 是 64 位可执行文件的变体（可选头 `Magic = 0x20B`），PE32 是 32 位变体（`0x10B`）。

所以同一个格式族里，“`.o` 和 `.exe` 不是一回事，但血缘相同”：`.o` 只有 COFF 头 + 段表 + 符号表 + 重定位；`.exe` 在 COFF 头后面多了可选的图像头、数据目录（导入表、导出表、重定位表、异常表……）。

## 3. COFF 目标文件的结构（实测）

本机手写样本 `sample2.S` 汇编出的 `s2-win.o`：

```
Idx Name          Size      VMA               LMA               File off  Algn
  0 .text         00000030  0000000000000000  0000000000000000  0000008c  2**4
                  CONTENTS, ALLOC, LOAD, READONLY, CODE
  1 .data         00000000  ...                ...               00000000  2**4
                  ALLOC, LOAD, DATA
  2 .bss          00000000  ...                ...               00000000  2**4
                  ALLOC
```

几个值得注意的细节：

- `.text` 大小 `0x30`，但符号表里 `.text` 的 `AUX scnlen` 是 `0x24`——多出来的 `0xC` 字节是 `0x90`（`nop`）填充，为了把函数尾对齐到 16 字节。`Algn 2**4` 就是对 16 字节对齐。
- `.data`/`.bss` 大小为 0，但段表里照样有这两项，这是 COFF 的固定骨架。
- 这个样本里**没有 `.pdata`/`.xdata`**，因为我没写 `.seh_*` 展开伪指令。gcc 生成的正常目标文件会带这两段，用于 Windows 结构化异常（SEH）的栈展开。

文件内部的四块内容：

| 结构 | 大小 | 关键字段 |
|---|---|---|
| COFF 文件头 | 20 字节 | `Machine = 0x8664`、`NumberOfSections`、`PointerToSymbolTable`、`NumberOfSymbols`、`SizeOfOptionalHeader`（目标文件为 0）、`Characteristics` |
| 段表项 | 40 字节/项 | 名称、`VirtualSize`、`SizeOfRawData`、`PointerToRawData`、重定位表偏移与数量、`Characteristics` |
| 重定位项 | 10 字节/项 | `VirtualAddress`(4)、`SymbolTableIndex`(4)、`Type`(2) |
| 符号表项 | 18 字节/项 | 名称(8，或字符串表偏移)、`Value`(4)、`SectionNumber`(2)、`Type`(2)、`StorageClass`(1)、`NumberOfAuxSymbols`(1) |

实测符号表（`objdump -t s2-win.o`）：

```
[  2](sec  1)(fl 0x00)(ty    0)(scl   3) (nx 1) 0x0000000000000000 .text
      AUX scnlen 0x24 nreloc 0 nlnno 0
[  8](sec  1)(fl 0x00)(ty    0)(scl   2) (nx 0) 0x0000000000000000 sample_fn
```

`scl 3` = `IMAGE_SYM_CLASS_STATIC`（段符号），`scl 2` = `IMAGE_SYM_CLASS_EXTERNAL`（外部符号，即我们的 `.globl sample_fn`）。段符号后面跟着 1 条 aux 记录（`nx 1`），这才是“段长度/重定位数量”的真实来源。

段属性（`Characteristics`）常用位：

| 标志 | 值 | 含义 |
|---|---|---|
| `IMAGE_SCN_CNT_CODE` | `0x00000020` | 含可执行代码 |
| `IMAGE_SCN_CNT_INITIALIZED_DATA` | `0x00000040` | 含已初始化数据 |
| `IMAGE_SCN_CNT_UNINITIALIZED_DATA` | `0x00000080` | 含未初始化数据（BSS） |
| `IMAGE_SCN_MEM_EXECUTE` | `0x20000000` | 可执行 |
| `IMAGE_SCN_MEM_READ` | `0x40000000` | 可读 |
| `IMAGE_SCN_MEM_WRITE` | `0x80000000` | 可写 |

## 4. PE 映像的结构（以本机 `gcc.exe` 实测）

```
D:\develops\tools\mingw64\bin\gcc.exe:     file format pei-x86-64
architecture: i386:x86-64, flags 0x00000103:
HAS_RELOC, EXEC_P, D_PAGED
start address 0x00000001400013f0
```

布局顺序：

1. **DOS 头**：`MZ` 开头，`e_lfanew`（偏移 `0x3C`）指向真正的 PE 头。
2. **PE 签名**：`50 45 00 00`，即 `PE\0\0`。
3. **COFF 头**：20 字节，字段同目标文件，只是这里带上了可选头。
4. **可选头**：PE32+，`Magic = 0x20B`；含 `ImageBase`（默认 `0x140000000`）、`SectionAlignment`（常见 `0x1000`）、`FileAlignment`（常见 `0x200`）、`AddressOfEntryPoint`、`Subsystem`（`3` = 控制台，`2` = GUI）。
5. **段表**：每项 40 字节，字段与 COFF 目标文件一致，只是这里同时有 `VirtualAddress` 和 `PointerToRawData`（“内存里在哪”和“文件里在哪”分开）。
6. **节内容** + **数据目录**（导入、导出、重定位、异常、TLS、资源等表的偏移与大小，PE32+ 有 16 项）。

实测段清单：

| 段 | 用途 |
|---|---|
| `.text` | 代码（`READONLY, CODE`） |
| `.data` | 已初始化可写数据 |
| `.rdata` | 只读数据（字符串、常量、导入表辅助结构） |
| `.pdata` | 函数展开信息表（RUNTIME_FUNCTION 数组，SEH 必需） |
| `.xdata` | 展开信息的具体内容（UNWIND_INFO） |
| `.bss` | 未初始化数据（文件里不占空间，`PointerToRawData = 0`） |
| `.idata` | 导入表 + IAT（`call *__imp_xxx(%rip)` 指向这里） |
| `.tls` | 线程局部存储模板 |
| `.rsrc` | 资源（图标、版本信息、manifest） |
| `.reloc` | 基址重定位（ASLR 用） |

## 5. AMD64 常用 COFF 重定位类型

| 名称 | 值 | 用途 |
|---|---|---|
| `IMAGE_REL_AMD64_ABSOLUTE` | `0x0000` | 空操作（填充用） |
| `IMAGE_REL_AMD64_ADDR64` | `0x0001` | 64 位绝对地址 |
| `IMAGE_REL_AMD64_ADDR32` | `0x0002` | 32 位绝对地址 |
| `IMAGE_REL_AMD64_ADDR32NB` | `0x0003` | 32 位 RVA（相对映像基址） |
| `IMAGE_REL_AMD64_REL32` | `0x0004` | 32 位相对位移（`call`/RIP 相对寻址都用它） |
| `IMAGE_REL_AMD64_SECTION` | `0x000A` | 段号（用于 `.pdata`/调试信息） |
| `IMAGE_REL_AMD64_SECREL` | `0x000B` | 段内偏移 |
| `IMAGE_REL_AMD64_SECREL7` | `0x000D` | 7 位段内偏移（指令编码用） |

对照 ELF：`call` 是 `R_X86_64_PLT32`、取数据地址是 `R_X86_64_PC32`，而 COFF 统一记成 `REL32`，由链接器按符号性质决定怎么补——这也是「同一份 `.S` 换个平台链接失败」的根源之一。

## 6. MinGW 特有的几件事

- **导入符号**：调用 DLL 里的函数时，真正可调用的是 `__imp_printf`（IAT 里的一项），汇编里写 `call *__imp_printf(%rip)`；直接 `call printf@PLT` 会被当成符号名 `printf@PLT`，链接时报未定义。
- **`.refptr` 段与伪重定位**：MinGW 为了支持「取 DLL 中变量地址」，会生成 `.refptr$xxx` 段存一个指针槽，配合 `__RUNTIME_PSEUDO_RELOC_LIST__` 在加载时修补；这是 MinGW 独有的机制，ELF 用 GOT/PLT 对应。
- **入口点**：不是 `main`，而是 CRT 的 `mainCRTStartup`（GUI 子系统时 `WinMainCRTStartup`）；它负责初始化、调 `main`、再 `exit`。
- **`.seh_*` 伪指令**：`.seh_proc` / `.seh_pushreg` / `.seh_setframe` / `.seh_endprologue` / `.seh_endproc` 会生成 `.pdata` + `.xdata`；不写就没有展开信息，异常穿过这个函数时栈会解不开。
- **子系统**：`-mwindows` 生成 GUI 子系统程序，入口变 `WinMain`；默认是控制台（`Subsystem = 3`）。
- **对齐**：COFF 段内按 16 字节对齐填充 `nop`（本机实测多出 12 字节），ELF 不做这种填充。

## 7. 与 ELF 的对照

| 维度 | PE/COFF（MinGW） | ELF64（WSL） |
|---|---|---|
| 目标文件后缀 | `.o`（gcc 产出）/ `.obj`（MSVC） | `.o` |
| 段名 | `.text`/`.data`/`.rdata`/`.pdata`/`.xdata`/`.idata`/`.reloc` | `.text`/`.data`/`.rodata`/`.eh_frame`/`.got`/`.plt` |
| 展开信息 | `.pdata` + `.xdata`（SEH） | `.eh_frame` / `.eh_frame_hdr` |
| 动态导入 | IAT（`__imp_`）+ `.refptr` | GOT/PLT（`@PLT`、`@GOTPCREL`） |
| 重定位 | `REL32` 一族 | `R_X86_64_PC32`/`PLT32`/`GOTPCREL` 等 |
| 符号前缀 | x86-64 无下划线（i386 才有 `_`） | 无 |
| 文件头 | DOS 头 + `PE\0\0` + COFF 头 + PE32+ 可选头 | ELF 头（`0x7F 'E' 'L' 'F'`）+ 段头表 |

## 8. 怎么读这些文件

```powershell
objdump -f file.o        # 只读文件头：格式、架构、flags
objdump -h file.o        # 段表：大小、对齐、属性
objdump -x file.exe      # 完整头信息：可选头字段 + 数据目录
objdump -t file.o        # 符号表（含 scl/aux）
objdump -r file.o        # 重定位表
objdump -d file.o        # 反汇编
```

其他工具：

```powershell
dumpbin /headers gcc.exe     # MSVC 自带，看 PE 头最直观
llvm-readobj --file-headers --sections file.exe
```

快速看内存布局还可以用 PowerShell 校验签名与版本：

```powershell
(Get-Item .\a.exe).VersionInfo | Format-List FileVersion, ProductName
Get-AuthenticodeSignature .\a.exe
```

## 9. 常见坑

1. **没有 red zone**：`rsp` 之下 128 字节在 Linux 可随便用，Windows 上随时被信号/异常踩掉。写叶子函数图省事用了 red zone，换平台就出随机崩溃。
2. **少写 `.seh_*`**：异常（C++ throw、SEH）跨过你的汇编函数时无法展开，表现为进程直接终止而不是正常异常流。
3. **`@PLT` 后缀**：语法能过、链接会炸（详见 `docs/mingw-vs-wsl-as-att.md`）。
4. **`.text` 有 `nop` 填充**：拿函数字节做指纹/打补丁时，两边长度不一致别当成 bug。
5. **`.pdata` 缺段**：手写汇编 + 不写 `.seh`，`objdump -h` 里就看不到 `.pdata`，调试器栈回溯会显示 `???`。

## 参考

- Microsoft PE 格式规范：https://learn.microsoft.com/en-us/windows/win32/debug/pe-format
- Microsoft x64 调用约定：https://learn.microsoft.com/en-us/cpp/build/x64-calling-convention
- GNU as / COFF 相关伪指令：https://sourceware.org/binutils/docs/as/
- 相关文档：`docs/mingw-vs-wsl-as-att.md`（同一份 AT&T 源码在两平台的行为差异）、`docs/calling-convention-win64-vs-sysv.md`（Win64 与 SysV 调用约定对照）
