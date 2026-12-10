# README

https://cs.lmu.edu/~ray/notes/nasmtutorial/

## AVX-512 可运行示例（`avx512/`）

`float` 点积（`zmm` + FMA）与 `u8×s8` 点积（`VPDPBUSD`，AVX512_VNNI）各有一份实现：f32 同时给 C intrinsics 和手写 AT&T 汇编，整数点积用手写汇编（GCC 15 把 VNNI intrinsic 挪进 avx10.2 头文件，只开 `-mavx512vnni` 会编译失败；而且经典 VNNI 只有 `vpdpbusd`/`vpdpwssd`，`vpdpbssd` 属于 AVX-VNNI-INT8 扩展，Zen 4 上跑会 #UD）。驱动里做运行时探测 + 标量对拍 + 计时。

```bash
make -C avx512          # 编译
make -C avx512 check    # 不依赖 CPU：用 objdump 确认确实生成了 zmm / vpdpbssd
./avx512/avx512_demo    # 运行；无 AVX-512 的机器会打印 skip 并以 0 退出
```

编译标志：`-mavx512f -mavx512dq -mavx512bw -mavx512vl -mavx512vnni -mfma`。
驱动 `main.c` 故意不带这些标志，避免在无 AVX-512 的机器上还没走到 CPUID 探测就被自动向量化的 512 位指令打断（SIGILL）。

CI：`.github/workflows/avx512.yml`——先编译，再用 `objdump` 校验 512 位指令存在（这一步与 runner 的 CPU 无关），最后在支持 AVX-512 的 runner 上真实执行并比对结果。

## 输入输出与文件读写（`io/`）

汇编语言本身没有“打印”或“存文件”的指令；stdin/stdout 与文件读写要通过操作系统系统调用或 C 库完成。

`io/io_demo.asm` 是一个不依赖 libc 的 Linux x86-64 示例：从 stdin 读取，写到 stdout，再创建文件、写入、重新读取并打印。

```bash
make -C io          # 编译
make -C io test     # 运行并校验 stdin/stdout 与文件内容
```

CI：`.github/workflows/io.yml`。原理、系统调用表和 Windows/macOS/FreeBSD/DOS 的差异见 [docs/input-output-and-file-io.md](docs/input-output-and-file-io.md)。

## 不用 OS 系统调用的裸机 I/O（`docs/baremetal-io/`）

不借助操作系统也能做输入输出：直接操作硬件寄存器。磁盘则只能读写原始扇区，按文件名访问需要自己实现文件系统。

`docs/baremetal-io/kernel.asm` 是一个纯汇编 Multiboot 内核：

- 轮询 COM1 串口（`0x3F8`）输出，并从接收寄存器读入一个字符；
- 用 ATA PIO 把数据写入磁盘 LBA 1，再读回逐字节比较；
- 没有 `syscall`、没有 libc、没有内核。

```bash
bash docs/baremetal-io/build.sh   # 需要 nasm、ld、objcopy、qemu-system-i386
```

CI：`.github/workflows/baremetal-io.yml`，在 QEMU 中运行并校验 `key=Z`、`ata=ok`、`done`。说明见 [docs/input-output-without-os.md](docs/input-output-without-os.md)。
