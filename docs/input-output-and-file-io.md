# 汇编语言支持输入输出和文件读写吗？

## 结论

**支持，但不是由“汇编指令”本身完成的。**

- 汇编语言只是一层机器指令的符号表示。CPU 指令里没有“打印字符串”或“保存文件”这种高级操作。
- 普通输入输出、文件读写通过**操作系统提供的接口**完成，常见有两条路：
  1. **系统调用（syscall）**：直接让内核读/写文件描述符；
  2. **C 标准库（libc）**：在汇编里调用 `printf`、`fopen`、`fread`、`fwrite` 等函数。
- 端口 I/O（`in` / `out` 指令）是另一类底层硬件 I/O，和 stdin/stdout、文件读写不是一回事。

本仓库新增了一个不依赖 libc 的 Linux x86-64 示例：

- 源码：[`io/io_demo.asm`](../io/io_demo.asm)
- 构建脚本：[`io/Makefile`](../io/Makefile)
- CI：`.github/workflows/io.yml`

它从 stdin 读一行，打印到 stdout；再创建文件、写入内容、重新读出并打印。

## 一、Linux x86-64 的系统调用约定

64 位 Linux 用 `syscall` 指令进入内核：

| 用途 | `rax` | 参数 1 (`rdi`) | 参数 2 (`rsi`) | 参数 3 (`rdx`) | 返回值 |
| --- | --- | --- | --- | --- | --- |
| `read` | 0 | fd | 缓冲区 | 字节数 | 实际读到的字节数，负数表示错误 |
| `write` | 1 | fd | 缓冲区 | 字节数 | 实际写入的字节数，负数表示错误 |
| `open` | 2 | 路径字符串 | flags | mode | 文件描述符，负数表示错误 |
| `close` | 3 | fd | — | — | 0 或负数 |
| `exit` | 60 | 退出码 | — | — | 不返回 |

三个标准文件描述符：

| fd | 名称 | 默认去向 |
| --- | --- | --- |
| 0 | stdin | 终端输入 / 管道 / 重定向文件 |
| 1 | stdout | 终端输出 / 管道 / 重定向文件 |
| 2 | stderr | 错误输出 |

`open` 常用 flags：

| flag | 值 | 含义 |
| --- | ---: | --- |
| `O_RDONLY` | 0 | 只读 |
| `O_WRONLY` | 1 | 只写 |
| `O_CREAT` | 64 | 文件不存在时创建 |
| `O_TRUNC` | 512 | 已存在时截断为 0 字节 |
| `O_EXCL` | 128 | 与 `O_CREAT` 合用，已存在则失败 |

## 二、示例程序的关键代码

### 1. 从 stdin 读

```asm
; read(0, inbuf, 511)
xor     eax, eax          ; SYS_read
xor     edi, edi          ; fd = stdin
lea     rsi, [rel inbuf]
mov     edx, 511
syscall
test    rax, rax
js      .fail             ; 负数 = -errno
mov     r12, rax          ; 实际读到的字节数
```

### 2. 向 stdout 写

```asm
; write(1, inbuf, r12)
mov     eax, 1            ; SYS_write
mov     edi, 1            ; fd = stdout
lea     rsi, [rel inbuf]
mov     rdx, r12
syscall
```

`stdout` 可以被 shell 重定向或接入管道，程序本身不需要知道输出去向：

```sh
./io_demo > out.txt
printf 'hello\n' | ./io_demo
```

### 3. 创建文件并写入

```asm
; fd = open("io_demo.txt", O_WRONLY|O_CREAT|O_TRUNC, 0644)
mov     eax, 2
lea     rdi, [rel filename]
mov     esi, 1 | 64 | 512
mov     edx, 0644o
syscall

; write(fd, file_body, file_body_len)
mov     eax, 1
mov     rdi, r13          ; open 返回的 fd
lea     rsi, [rel file_body]
mov     edx, file_body_len
syscall

; close(fd)
mov     eax, 3
mov     rdi, r13
syscall
```

### 4. 重新打开并读取

```asm
; fd = open("io_demo.txt", O_RDONLY, 0)
mov     eax, 2
lea     rdi, [rel filename]
xor     esi, esi
xor     edx, edx
syscall

; read(fd, filebuf, 511)
xor     eax, eax
mov     rdi, r13
lea     rsi, [rel filebuf]
mov     edx, 511
syscall
```

完整代码见 [`io/io_demo.asm`](../io/io_demo.asm)。

## 三、构建与运行

```sh
make -C io
printf 'hello from stdin\n' | ./io/io_demo
```

预期输出：

```text
stdin: hello from stdin
file: written by NASM io_demo
```

同时会生成 `io/io_demo.txt`，内容为 `written by NASM io_demo`。

自动化测试：

```sh
make -C io test
```

该目标会：

1. 用固定输入运行程序；
2. 检查 stdout 中的 `stdin:` 和 `file:` 两行；
3. 检查 `io_demo.txt` 是否存在且内容正确。

## 四、其他平台怎么写

### Windows x64

不直接用 Linux 的 `syscall` 编号。常见做法：

- 调用 Win32 API：`CreateFileA` / `ReadFile` / `WriteFile` / `CloseHandle`；
- 或链接 C 运行库：`fopen` / `fread` / `fwrite` / `fclose`；
- 汇编器可用 MASM（`ml64`）或 NASM（`-f win64`），再与 `kernel32.lib` / UCRT 链接。

### macOS x86-64

macOS 是 BSD 系统调用，编号写成 `0x2000000 | n`：

| 操作 | 编号 |
| --- | ---: |
| `read` | `0x2000003` |
| `write` | `0x2000004` |
| `open` | `0x2000005` |
| `close` | `0x2000006` |

仓库原有的 [`createfile.asm`](../createfile.asm) 就是 macOS 版本，演示独占创建文件并写入一个字符。

### FreeBSD x86-64

FreeBSD amd64 的系统调用编号与 Linux 不同，例如 `read=3`、`write=4`、`open=5`、`close=6`、`exit=1`。语法仍是 `syscall`，但编号和 flags 要以 FreeBSD 的 `sys/syscall.h` 为准。

### 16 位 DOS

DOS 用中断而不是 `syscall`：

| 功能 | 中断/功能号 |
| --- | --- |
| 创建文件 | `INT 21h`, `AH=3Ch`（存在则截断）或 `AH=5Bh`（存在则失败） |
| 写入文件 | `INT 21h`, `AH=40h` |
| 读取文件 | `INT 21h`, `AH=3Fh` |
| 关闭文件 | `INT 21h`, `AH=3Eh` |

详见 [`docs/doc.txt`](doc.txt)。

## 五、CI 验证

工作流 `.github/workflows/io.yml` 在 `ubuntu-latest` 上：

1. 安装 NASM；
2. `make -C io` 生成静态 ELF；
3. `make -C io test` 运行并校验 stdin/stdout 与文件内容；
4. 上传 `io_demo`、`io_demo.out`、`io_demo.txt` 作为 artifact。

查看运行日志：

```sh
gh run list --workflow io.yml
gh run watch
gh run view --log
```

## 六、注意事项

- `read` / `write` 的返回值是**实际字节数**，可能小于请求值；生产代码应循环处理短读/短写。
- 系统调用可能被信号打断（`EINTR`），健壮实现需要重试。
- 文件内容按字节处理，不做编码转换；文本换行、UTF-8 等由使用方约定。
- 本例为了简洁，把 `open` 的 flags 直接写成数值；可读性更好的做法是用 `%define` 或从系统头文件生成常量。
- 写文件示例使用 `O_TRUNC`，会清空已有文件；若要“存在则失败”，应使用 `O_CREAT|O_EXCL`（参考 macOS 的 `createfile.asm`）。
