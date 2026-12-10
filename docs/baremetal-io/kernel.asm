; ---------------------------------------------------------------------------
; kernel.asm - 纯汇编裸机 I/O 示例（不调用任何 OS syscall）
;
; 运行方式：由 ../baremetal/start.asm 的 Multiboot 引导代码设置好栈后，
; 调用这里的 kernel_main。所有操作都直接访问硬件端口：
;
;   输出：COM1 串口（0x3F8），QEMU 可把它重定向到标准输出
;   输入：COM1 串口接收寄存器（轮询 LSR bit0），CI 通过 stdin 送入一个字符
;   存储：ATA PIO，直接读写磁盘 LBA 1 的 512 字节扇区
;
; 这里没有 Linux/Windows/macOS 内核，也没有 read/write/open 系统调用；
; 只有 x86 的 in/out 指令和硬件寄存器。
;
; 构建：见 build.sh
; ---------------------------------------------------------------------------

bits 32

%define COM1        0x3F8
%define COM1_DATA   (COM1 + 0)
%define COM1_IER    (COM1 + 1)
%define COM1_FCR    (COM1 + 2)
%define COM1_LCR    (COM1 + 3)
%define COM1_MCR    (COM1 + 4)
%define COM1_LSR    (COM1 + 5)

%define ATA_DATA    0x1F0
%define ATA_ERROR   0x1F1
%define ATA_COUNT   0x1F2
%define ATA_LBA0    0x1F3
%define ATA_LBA1    0x1F4
%define ATA_LBA2    0x1F5
%define ATA_DRIVE   0x1F6
%define ATA_STATUS  0x1F7

%define ATA_SR_BSY  0x80
%define ATA_SR_DRQ  0x08
%define ATA_SR_ERR  0x01

%define ATA_CMD_READ  0x20
%define ATA_CMD_WRITE 0x30
%define ATA_CMD_FLUSH 0xE7

section .text
global kernel_main

; ---------------------------------------------------------------------------
; 入口：串口输出 -> 串口输入 -> ATA 写/读校验 -> 结束
; ---------------------------------------------------------------------------
kernel_main:
        cld
        call    serial_init

        mov     esi, msg_banner
        call    serial_puts

        ; -------- 1. 输入：轮询 COM1，等待一个字节 --------
        mov     ecx, 0x2000000              ; 轮询上限，避免无输入时死等
.wait_key:
        mov     dx, COM1_LSR
        in      al, dx
        test    al, 0x01                    ; bit0 = 接收数据就绪
        jnz     .got_key
        dec     ecx
        jnz     .wait_key

        mov     esi, msg_key_none
        call    serial_puts
        jmp     .after_key

.got_key:
        mov     dx, COM1_DATA
        in      al, dx
        movzx   eax, al
        push    eax                         ; 保存读到的字符
        mov     esi, msg_key
        call    serial_puts
        pop     eax
        call    serial_putc
        mov     al, 10
        call    serial_putc
.after_key:

        ; -------- 2. 存储：ATA PIO 写 LBA 1，再读回并比较 --------
        call    ata_test
        test    eax, eax
        jz      .ata_fail

        mov     esi, msg_ata_ok
        call    serial_puts
        jmp     .done

.ata_fail:
        mov     esi, msg_ata_fail
        call    serial_puts

.done:
        mov     esi, msg_done
        call    serial_puts

.hang:
        cli
        hlt
        jmp     .hang

; ---------------------------------------------------------------------------
; 串口 16550 UART
; ---------------------------------------------------------------------------
serial_init:
        mov     dx, COM1_IER
        xor     al, al
        out     dx, al                      ; 关闭中断

        mov     dx, COM1_LCR
        mov     al, 0x80                    ; DLAB=1，准备设置波特率
        out     dx, al

        mov     dx, COM1_DATA
        mov     al, 3                       ; divisor = 3 -> 38400 baud
        out     dx, al
        mov     dx, COM1_IER
        xor     al, al
        out     dx, al

        mov     dx, COM1_LCR
        mov     al, 0x03                    ; 8N1
        out     dx, al

        mov     dx, COM1_FCR
        mov     al, 0xC7                    ; 启用 FIFO
        out     dx, al

        mov     dx, COM1_MCR
        mov     al, 0x0B                    ; DTR/RTS，中断关闭
        out     dx, al
        ret

; al = 要发送的字符
serial_putc:
        push    eax
        push    edx
        mov     ah, al
.wait:
        mov     dx, COM1_LSR
        in      al, dx
        test    al, 0x20                    ; bit5 = THR 空
        jz      .wait
        mov     dx, COM1_DATA
        mov     al, ah
        out     dx, al
        pop     edx
        pop     eax
        ret

; esi = NUL 结尾字符串
serial_puts:
        push    eax
.next:
        lodsb
        test    al, al
        jz      .done
        cmp     al, 10
        jne     .put
        push    eax
        mov     al, 13                      ; CRLF
        call    serial_putc
        pop     eax
.put:
        call    serial_putc
        jmp     .next
.done:
        pop     eax
        ret

; ---------------------------------------------------------------------------
; ATA PIO：写 LBA 1，清空缓冲区，再读回并逐字节比较
; 返回 eax=1 成功，eax=0 失败
; ---------------------------------------------------------------------------
ata_test:
        ; 清零 ata_buf，再把 pattern 复制到开头
        mov     edi, ata_buf
        mov     ecx, 128                    ; 512 字节 = 128 dword
        xor     eax, eax
        cld
        rep     stosd

        mov     esi, pattern
        mov     edi, ata_buf
        mov     ecx, pattern_len
        rep     movsb

        call    ata_write
        test    eax, eax
        jz      .fail

        ; 清空缓冲区，确保读回的内容来自磁盘而不是残留内存
        mov     edi, ata_buf
        mov     ecx, 128
        xor     eax, eax
        rep     stosd

        call    ata_read
        test    eax, eax
        jz      .fail

        mov     esi, pattern
        mov     edi, ata_buf
        mov     ecx, pattern_len
        cld
        repe    cmpsb
        jne     .fail

        mov     eax, 1
        ret
.fail:
        xor     eax, eax
        ret

ata_wait_bsy:
        mov     ecx, 0x1000000
.loop:
        mov     dx, ATA_STATUS
        in      al, dx
        test    al, ATA_SR_BSY
        jz      .ok
        dec     ecx
        jnz     .loop
.ok:
        ret

; 返回 CF=0 表示 DRQ 就绪，CF=1 表示失败/超时
ata_wait_drq:
        mov     ecx, 0x1000000
.loop:
        mov     dx, ATA_STATUS
        in      al, dx
        test    al, ATA_SR_BSY
        jnz     .next
        test    al, ATA_SR_DRQ
        jnz     .ok
        test    al, ATA_SR_ERR
        jnz     .fail
.next:
        dec     ecx
        jnz     .loop
.fail:
        stc
        ret
.ok:
        clc
        ret

; 设置 LBA 1、1 个扇区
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
        mov     al, 0xE0                    ; master + LBA28
        out     dx, al
        ret

ata_write:
        call    ata_wait_bsy
        call    ata_set_lba1

        mov     dx, ATA_STATUS
        mov     al, ATA_CMD_WRITE
        out     dx, al

        call    ata_wait_drq
        jc      .fail

        mov     dx, ATA_DATA
        mov     esi, ata_buf
        mov     ecx, 256
        cld
        rep     outsw

        ; flush cache，确保数据真正写入镜像
        mov     dx, ATA_STATUS
        mov     al, ATA_CMD_FLUSH
        out     dx, al
        call    ata_wait_bsy

        mov     eax, 1
        ret
.fail:
        xor     eax, eax
        ret

ata_read:
        call    ata_wait_bsy
        call    ata_set_lba1

        mov     dx, ATA_STATUS
        mov     al, ATA_CMD_READ
        out     dx, al

        call    ata_wait_drq
        jc      .fail

        mov     dx, ATA_DATA
        mov     edi, ata_buf
        mov     ecx, 256
        cld
        rep     insw

        mov     eax, 1
        ret
.fail:
        xor     eax, eax
        ret

; ---------------------------------------------------------------------------
section .data
msg_banner:     db "baremetal-io: no syscalls, direct hardware", 10, 0
msg_key:        db "key=", 0
msg_key_none:   db "key=none", 10, 0
msg_ata_ok:     db "ata=ok", 10, 0
msg_ata_fail:   db "ata=fail", 10, 0
msg_done:       db "done", 10, 0

pattern:        db "NASM-BAREMETAL-ATA", 0
pattern_len     equ $ - pattern

; ---------------------------------------------------------------------------
section .bss
align 16
ata_buf:        resb 512
