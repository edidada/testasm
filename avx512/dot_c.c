/*
 * AVX-512 演示 —— C intrinsics 版
 *
 *   dot_f32_avx512 : float 点积，两条 zmm 累加链 + FMA（每轮 32 个 float）
 *   dot_i8_avx512  : int8 点积，VPDPBSSD 指令（AVX512_VNNI，每轮 64 字节）
 *
 * 编译标志：-mavx512f -mavx512dq -mavx512bw -mavx512vl -mavx512vnni -mfma
 * 前提：n 为 32（f32）/ 64（i8）的整数倍。
 */
#include <immintrin.h>
#include <stddef.h>
#include <stdint.h>

float dot_f32_avx512(const float *a, const float *b, size_t n)
{
    __m512 acc0 = _mm512_setzero_ps();
    __m512 acc1 = _mm512_setzero_ps();

    for (size_t i = 0; i < n; i += 32) {
        acc0 = _mm512_fmadd_ps(_mm512_loadu_ps(a + i),
                               _mm512_loadu_ps(b + i), acc0);
        acc1 = _mm512_fmadd_ps(_mm512_loadu_ps(a + i + 16),
                               _mm512_loadu_ps(b + i + 16), acc1);
    }

    return _mm512_reduce_add_ps(_mm512_add_ps(acc0, acc1));
}

int64_t dot_i8_avx512(const int8_t *a, const int8_t *b, size_t n)
{
    __m512i acc = _mm512_setzero_si512();

    for (size_t i = 0; i < n; i += 64) {
        __m512i va = _mm512_loadu_si512((const void *)(a + i));
        __m512i vb = _mm512_loadu_si512((const void *)(b + i));
        /* 每条指令完成 4 组 int8 乘加，结果累加到 16 个 int32 通道 */
        acc = _mm512_dpbssd_epi32(acc, va, vb);
    }

    return (int64_t)_mm512_reduce_add_epi32(acc);
}
