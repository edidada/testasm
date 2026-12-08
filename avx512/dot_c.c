/*
 * AVX-512 演示 —— C intrinsics 版
 *
 *   dot_f32_avx512 : float 点积，两条 zmm 累加链 + FMA（每轮 32 个 float）
 *
 * 编译标志：-mavx512f -mavx512dq -mavx512bw -mavx512vl -mfma
 * 前提：n 为 32 的整数倍。
 *
 * 说明：int8/int16 的 VNNI 点积放在 dot_asm.S 里用 vpdpbssd 手写实现。
 * 原因是 GCC 15 把 `_mm512_dpbssd_epi32` 挪进了 avx10_2-512mediaintrin.h，
 * 只开 -mavx512vnni 时会报 “target specific option mismatch”；
 * 手写汇编不受各版本 intrinsic 头文件改动影响。
 */
#include <immintrin.h>
#include <stddef.h>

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
