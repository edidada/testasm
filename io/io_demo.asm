; ---------------------------------------------------------------------------
; io_demo.asm - Linux x86-64 输入输出与文件读写示例
;
; 演示四件事：
;   1. 从 stdin（fd 0）读数据
;   2. 向 stdout（fd 1）写数据
;   3. 创建/截断文件并写入内容
;   4. 重新打开文件、读出内容并打印
;
; 只用 Linux x86-64 系统调用，不链接 libc：
;   read = 0, write = 1, open = 2, close = 3, exit = 60
;
; 构建：
;   nasm -f elf64 -g -F dwarf io_demo.asm -o io_demo.o
;   ld -o io_demo io_demo.o
;
; 运行：
;   printf 'hello from stdin\n' | ./io_demo
;
; 预期输出：
;   stdin: hello from stdin
;   file: written by NASM io_demo
; ---------------------------------------------------------------------------

default rel

%define SYS_read   0
%define SYS_write  1
%define SYS_open   2
%define SYS_close  3
%define SYS_exit   60

%define O_WRONLY   1
%define O_CREAT    64
%define O_TRUNC    512
%define MODE_0644  0644o

section .bss
inbuf:      resb 512
filebuf:    resb 512

section .data
msg_stdin:  db "stdin: "
msg_stdin_len equ $ - msg_stdin

msg_file:   db "file: "
msg_file_len equ $ - msg_file

newline:    db 10

filename:   db "io_demo.txt", 0

file_body:  db "written by NASM io_demo", 10
file_body_len equ $ - file_body

section .text
global _start

_start:
        ; ---------------------------------------------------------------
        ; 1. read(0, inbuf, sizeof(inbuf) - 1)
        ; ---------------------------------------------------------------
        xor     eax, eax                    ; SYS_read
        xor     edi, edi                    ; fd = stdin
        lea     rsi, [rel inbuf]
        mov     edx, 511                    ; 留一个字节给 NUL（本示例不依赖它）
        syscall
        test    rax, rax
        js      .fail
        mov     r12, rax                    ; r12 = 实际读到的字节数

        ; ---------------------------------------------------------------
        ; 2. write(1, "stdin: ", 7) + write(1, inbuf, r12)
        ; ---------------------------------------------------------------
        lea     rsi, [rel msg_stdin]
        mov     edx, msg_stdin_len
        call    write_stdout

        lea     rsi, [rel inbuf]
        mov     rdx, r12
        call    write_stdout

        ; 如果输入本身以换行结尾，就不再补一个换行
        test    r12, r12
        jz      .no_newline
        lea     rbx, [rel inbuf]
        cmp     byte [rbx + r12 - 1], 10
        je      .no_newline

        lea     rsi, [rel newline]
        mov     edx, 1
        call    write_stdout
.no_newline:

        ; ---------------------------------------------------------------
        ; 3. fd = open("io_demo.txt", O_WRONLY|O_CREAT|O_TRUNC, 0644)
        ;    write(fd, file_body, file_body_len)
        ;    close(fd)
        ; ---------------------------------------------------------------
        mov     eax, SYS_open
        lea     rdi, [rel filename]
        mov     esi, O_WRONLY | O_CREAT | O_TRUNC
        mov     edx, MODE_0644
        syscall
        test    rax, rax
        js      .fail
        mov     r13, rax                    ; r13 = 文件描述符

        mov     eax, SYS_write
        mov     rdi, r13
        lea     rsi, [rel file_body]
        mov     edx, file_body_len
        syscall
        cmp     rax, file_body_len
        jne     .fail_close

        mov     eax, SYS_close
        mov     rdi, r13
        syscall
        test    rax, rax
        js      .fail

        ; ---------------------------------------------------------------
        ; 4. fd = open("io_demo.txt", O_RDONLY, 0)
        ;    read(fd, filebuf, sizeof(filebuf) - 1)
        ;    close(fd)
        ;    打印 "file: " + 文件内容
        ; ---------------------------------------------------------------
        mov     eax, SYS_open
        lea     rdi, [rel filename]
        xor     esi, esi                    ; O_RDONLY
        xor     edx, edx
        syscall
        test    rax, rax
        js      .fail
        mov     r13, rax

        xor     eax, eax                    ; SYS_read
        mov     rdi, r13
        lea     rsi, [rel filebuf]
        mov     edx, 511
        syscall
        test    rax, rax
        js      .fail_close
        mov     r12, rax

        mov     eax, SYS_close
        mov     rdi, r13
        syscall
        test    rax, rax
        js      .fail

        lea     rsi, [rel msg_file]
        mov     edx, msg_file_len
        call    write_stdout

        lea     rsi, [rel filebuf]
        mov     rdx, r12
        call    write_stdout

        ; exit(0)
        xor     edi, edi
        mov     eax, SYS_exit
        syscall

.fail_close:
        ; 写文件失败时仍尝试关闭 fd，然后以 1 退出
        mov     eax, SYS_close
        mov     rdi, r13
        syscall
.fail:
        mov     edi, 1
        mov     eax, SYS_exit
        syscall

; ---------------------------------------------------------------------------
; write_stdout: write(1, rsi, rdx)
;   入参：rsi = 缓冲区，rdx = 字节数
;   失败时直接 exit(1)
; ---------------------------------------------------------------------------
write_stdout:
        mov     eax, SYS_write
        mov     edi, 1
        syscall
        test    rax, rax
        js      .fail
        ret
.fail:
        mov     edi, 1
        mov     eax, SYS_exit
        syscall

section .note.GNU-stack noalloc noexec nowrite progbits
