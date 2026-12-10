# 不用操作系统系统调用能做输入输出和文件读写吗？

## 结论

**能，但要区分两个层次。**

- **输入输出**：可以完全不用 OS。裸机程序直接操作硬件寄存器就能收发数据：
  - 串口 UART（x86 上是端口 `in` / `out`，ARM 上常是 MMIO）；
  - VGA 文本显存 `0xB8000`（`mov [0xB8000], ax` 直接把字符写进屏幕）；
  - PS/2 键盘控制器端口 `0x60` / `0x64`；
  - 网卡、USB、GPIO 等设备寄存器。
- **“文件”读写**：没有 OS 就没有文件系统。裸机只能读写**原始块设备**：
  - ATA PIO 的 LBA 扇区（本示例）；
  - NVMe 队列、SD 卡、SPI Flash 等。

  想按“文件名 + 目录”读写，就得在裸机里自己实现一个文件系统（FAT16/FAT32、ext2、LittleFS……），或者使用现成的嵌入式文件系统库。**文件系统是软件层，不是硬件能力。**

另一个容易混淆的点：`in` / `out` 指令不是“系统调用”。它们是 x86 的 I/O 端口指令，在 ring 0 直接和芯片对话；`syscall` 才是“请求内核代为操作”。

## 一、OS 路径 vs 裸机路径

| 能力 | 有 OS（用户态） | 裸机（ring 0） |
| --- | --- | --- |
| 打印字符 | `write(1, ...)` / `printf` | 写 UART 数据寄存器或 VGA 显存 |
| 读键盘 | `read(0, ...)` | 轮询/中断读 PS/2 端口 `0x60` |
| 写磁盘 | `write(fd, ...)` → 文件系统 → 块设备驱动 | 直接给 ATA/NVMe 控制器发命令 |
| 文件名/目录 | 内核文件系统 | 自己做文件系统，或只按扇区号访问 |
| 权限/隔离 | 有 | 没有，代码能碰任何硬件 |

## 二、可运行的纯汇编裸机示例

本仓库新增：

- 内核：[`docs/baremetal-io/kernel.asm`](baremetal-io/kernel.asm)
- 引导代码：复用 [`docs/baremetal/start.asm`](baremetal/start.asm)（Multiboot，设置栈后调用 `kernel_main`）
- 构建 / 运行：[`docs/baremetal-io/build.sh`](baremetal-io/build.sh)
- CI：`.github/workflows/baremetal-io.yml`

程序做了三件事，全程没有 `syscall`、没有 libc、没有内核：

1. 初始化 COM1 串口（`0x3F8`），输出 banner；
2. 轮询串口接收寄存器，读入一个字符并回显；
3. 用 ATA PIO 把一段字符串写入磁盘 LBA 1，清空内存缓冲后再读回，逐字节比较。

### 1. 串口输出：直接写端口

```asm
%define COM1_DATA 0x3F8
%define COM1_LSR  0x3FD

; al = 字符
serial_putc:
        push    eax
        push    edx
        mov     ah, al
.wait:
        mov     dx, COM1_LSR
        in      al, dx
        test    al, 0x20            ; bit5 = THR 空，可以发下一个字节
        jz      .wait
        mov     dx, COM1_DATA
        mov     al, ah
        out     dx, al
        pop     edx
        pop     eax
        ret
```

`out dx, al` 把字节送进 16550 UART 的发送寄存器；QEMU 用 `-serial stdio` 把它接到终端。

### 2. 串口输入：轮询接收寄存器

```asm
%define COM1_DATA 0x3F8
%define COM1_LSR  0x3FD

.wait_key:
        mov     dx, COM1_LSR
        in      al, dx
        test    al, 0x01            ; bit0 = 收到数据
        jnz     .got_key
        dec     ecx                 ; 超时计数，避免无输入时死等
        jnz     .wait_key
        jmp     .no_key

.got_key:
        mov     dx, COM1_DATA
        in      al, dx              ; al = 读到的字符
```

生产环境一般用中断（IRQ4）代替忙等，但轮询更能说明“没有 OS 也能收数据”。

### 3. 块设备写入：ATA PIO

```asm
%define ATA_DATA   0x1F0
%define ATA_COUNT  0x1F2
%define ATA_LBA0   0x1F3
%define ATA_LBA1   0x1F4
%define ATA_LBA2   0x1F5
%define ATA_DRIVE  0x1F6
%define ATA_STATUS 0x1F7

; 选择 master + LBA28，扇区号 1，数量 1
ata_set_lba1:
        mov     dx, ATA_COUNT
        mov     al, 1
        out     dx, al
        mov     dx, ATA_LBA0
        mov     al, 1
        out     dx, al
        mov     dx, ATA_LBA1
        xor     al, al
        out     dx, al
        mov     dx, ATA_LBA2
        xor     al, al
        out     dx, al
        mov     dx, ATA_DRIVE
        mov     al, 0xE0            ; master + LBA28
        out     dx, al
        ret

; 写 1 个 512 字节扇区：缓冲区 ata_buf
ata_write:
        call    ata_wait_bsy
        call    ata_set_lba1
        mov     dx, ATA_STATUS
        mov     al, 0x30            ; WRITE SECTORS
        out     dx, al
        call    ata_wait_drq
        jc      .fail
        mov     dx, ATA_DATA
        mov     esi, ata_buf
        mov     ecx, 256            ; 256 个 word = 512 字节
        cld
        rep     outsw               ; 数据从 CPU 搬到磁盘控制器
        mov     dx, ATA_STATUS
        mov     al, 0xE7            ; FLUSH CACHE
        out     dx, al
        call    ata_wait_bsy
        mov     eax, 1
        ret
.fail:
        xor     eax, eax
        ret
```

读取方向对称：发 `0x20`（READ SECTORS），等 DRQ，然后 `rep insw` 把 256 个 word 读进缓冲区。

完整实现（含 BSY/DRQ 超时、读回比较）见 [`docs/baremetal-io/kernel.asm`](baremetal-io/kernel.asm)。

## 三、构建与运行

依赖：`nasm`、`ld`、`objcopy`、`qemu-system-i386`。

```sh
bash docs/baremetal-io/build.sh
```

脚本会：

1. 汇编 `start.asm` 与 `kernel.asm`；
2. 用 `docs/baremetal/link.ld` 链接成 Multiboot ELF，再 `objcopy` 成 raw binary；
3. 创建 4 个扇区的 `disk.img`；
4. 用 QEMU 启动，1 秒后通过 stdin 送入字符 `Z`；
5. 检查串口输出里的 `key=Z`、`ata=ok`、`done`。

实测输出：

```text
baremetal-io: no syscalls, direct hardware
key=Z
ata=ok
done
qemu-system-i386: terminating on signal 15 from pid ... (timeout)
PASS: UART input/output and ATA sector read/write all worked
```

QEMU 的 `timeout` 退出码 124 属预期：内核完成后执行 `cli; hlt` 死循环，没有“返回 OS”这回事。

## 四、还有哪些“无 OS”的 I/O 方式

| 目标 | 方式 | 说明 |
| --- | --- | --- |
| 屏幕文字 | VGA 文本缓冲 `0xB8000` | 每字符 2 字节：ASCII + 属性；最经典的裸机 Hello World |
| 键盘 | PS/2 端口 `0x60` / `0x64` | 读扫描码，自己做键位映射 |
| 串口 | 16550 UART 端口 / MMIO | 本示例；QEMU `-serial` 可接文件或终端 |
| 磁盘 | ATA PIO / AHCI / NVMe | 裸机只能按扇区读写；文件系统要自己实现 |
| 嵌入式存储 | SPI NOR/NAND Flash、SD/MMC | 常见于 MCU；通常配合 LittleFS/FatFs |
| 网络 | e1000 / virtio-net 寄存器与 DMA 环 | 需要自己实现协议栈才能谈 socket |

## 五、边界与注意事项

- **没有文件系统就没有“文件”**：本示例写的是 LBA 1 的原始扇区。要 `open("a.txt")`，得先实现目录项、簇分配、元数据等。
- **没有驱动抽象**：换一块磁盘控制器（IDE → AHCI → NVMe），代码就要重写。
- **没有保护**：裸机代码在 ring 0，一条错误的 `out` 就可能改掉设备状态。
- **轮询 vs 中断**：示例用轮询便于观察；真实系统多用中断 + DMA，减少 CPU 空转。
- **持久化**：QEMU 的 `disk.img` 是普通文件，写扇区就是写这个文件；真实机器上则落到磁盘介质。
- **安全**：不要在没有权限的机器上直接操作真实磁盘设备；示例只在 QEMU 的临时镜像上运行。

## 六、CI 验证

`.github/workflows/baremetal-io.yml` 在 `ubuntu-latest` 上安装 `nasm` 与 `qemu-system-x86`，执行 `build.sh`，并上传 `kernel.bin`、`kernel.elf`、`disk.img`、`serial.out`。

查看日志：

```sh
gh run list --workflow baremetal-io.yml
gh run view --log
```
