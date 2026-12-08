/*
 * AVX-512 演示 —— 手写汇编版（AT&T 语法，gcc 驱动汇编 + 链接）
 *
 *   float dot_f32_avx512_asm(const float *a, const float *b, size_t n)
 *   int64_t dot_i8_avx512_asm(const int8_t *a, const int8_t *b, size_t n)
 *
 * SysV AMD64 ABI: rdi = a, rsi = b, rdx = n
 *   f32 版要求 n 为 32 的整数倍，i8 版要求 n 为 64 的整数倍。
 */

        .text

/* ------------------------------------------------------------------ */
/* float 点积：两条 zmm 累加链 + FMA，每轮 32 个 float                 */
/* ------------------------------------------------------------------ */
        .globl  dot_f32_avx512_asm
        .type   dot_f32_avx512_asm, @function
dot_f32_avx512_asm:
        vxorps  %xmm0, %xmm0, %xmm0          /* acc0 = 0（同时清零整个 zmm0） */
        vxorps  %xmm1, %xmm1, %xmm1          /* acc1 = 0 */
        shrq    $5, %rdx                     /* rdx = n / 32 */
        jz      .Lf32_reduce

.Lf32_loop:
        vmovups (%rdi), %zmm2                /* a[0..15]  */
        vmovups (%rsi), %zmm3                /* b[0..15]  */
        vfmadd231ps %zmm3, %zmm2, %zmm0      /* acc0 += a*b */
        vmovups 64(%rdi), %zmm2              /* a[16..31] */
        vmovups 64(%rsi), %zmm3              /* b[16..31] */
        vfmadd231ps %zmm3, %zmm2, %zmm1      /* acc1 += a*b */
        addq    $128, %rdi
        addq    $128, %rsi
        decq    %rdx
        jnz     .Lf32_loop

.Lf32_reduce:
        vaddps  %zmm1, %zmm0, %zmm0          /* 合并两条累加链 -> 16 个部分和 */
        vextractf32x8 $1, %zmm0, %ymm1
        vaddps  %ymm1, %ymm0, %ymm0          /* 16 -> 8 */
        vextractf128 $1, %ymm0, %xmm1
        vaddps  %xmm1, %xmm0, %xmm0          /* 8 -> 4 */
        vshufps $0x4e, %xmm0, %xmm0, %xmm1
        vaddps  %xmm1, %xmm0, %xmm0          /* 4 -> 2 */
        vshufps $0xb1, %xmm0, %xmm0, %xmm1
        vaddps  %xmm1, %xmm0, %xmm0          /* 2 -> 1，返回值在 xmm0 */
        ret

        .size   dot_f32_avx512_asm, .-dot_f32_avx512_asm

/* ------------------------------------------------------------------ */
/* int8 点积：VPDPBSSD（AVX512_VNNI），一条指令做 4 组 int8 乘加        */
/* ------------------------------------------------------------------ */
        .globl  dot_i8_avx512_asm
        .type   dot_i8_avx512_asm, @function
dot_i8_avx512_asm:
        vpxord  %zmm0, %zmm0, %zmm0          /* 16 个 int32 累加器清零 */
        shrq    $6, %rdx                     /* rdx = n / 64 */
        jz      .Li8_reduce

.Li8_loop:
        vmovdqu8 (%rdi), %zmm1               /* a[0..63] */
        vmovdqu8 (%rsi), %zmm2               /* b[0..63] */
        vpdpbssd %zmm2, %zmm1, %zmm0         /* acc += a*b（有符号×有符号） */
        addq    $64, %rdi
        addq    $64, %rsi
        decq    %rdx
        jnz     .Li8_loop

.Li8_reduce:
        vextracti64x4 $1, %zmm0, %ymm1
        vpaddd  %ymm1, %ymm0, %ymm0          /* 16 -> 8 个 int32 */
        vextracti128 $1, %ymm0, %xmm1
        vpaddd  %xmm1, %xmm0, %xmm0          /* 8 -> 4 */
        vphaddd %xmm0, %xmm0, %xmm0          /* 4 -> 2 */
        vphaddd %xmm0, %xmm0, %xmm0          /* 2 -> 1 */
        vmovd   %xmm0, %eax                  /* 返回值走 rax */
        ret

        .size   dot_i8_avx512_asm, .-dot_i8_avx512_asm

        /* 显式声明非可执行栈，避免链接器告警 */
        .section .note.GNU-stack,"",@progbits
