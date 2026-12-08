/*
 * AVX-512 演示驱动
 *
 *  1) 运行时探测 AVX-512（CPUID / __builtin_cpu_supports），不支持就安全跳过，
 *     保证同一份二进制在任何 x86-64 机器上都能跑；
 *  2) 与标量参考实现对拍，校验 C intrinsics 版和手写汇编版结果一致；
 *  3) 给出 scalar / intrinsics / asm 的耗时对比。
 *
 * 注意：本文件故意不带 -mavx512* 编译标志，避免编译器在这里自动向量化出
 * 512 位指令，导致在没有 AVX-512 的机器上还没走到探测就 SIGILL。
 */
#define _POSIX_C_SOURCE 200809L

#include <cpuid.h>
#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

extern float   dot_f32_avx512(const float *a, const float *b, size_t n);
extern float   dot_f32_avx512_asm(const float *a, const float *b, size_t n);
extern int64_t dot_u8s8_avx512_asm(const uint8_t *a, const int8_t *b, size_t n);

#define N_F32 (1u << 20)  /* 1M 个 float，32 的整数倍 */
#define N_I8  (1u << 12)  /* 4096 个 int8，64 的整数倍，int32 累加不会溢出 */

static uint64_t rng_state = 0x243F6A8885A308D3ull;

static uint32_t xorshift32(void)
{
    uint64_t x = rng_state;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    rng_state = x;
    return (uint32_t)(x & 0xFFFFFFFFu);
}

static double now_ms(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e3 + (double)ts.tv_nsec / 1e6;
}

static float dot_f32_scalar(const float *a, const float *b, size_t n)
{
    double s = 0.0;
    for (size_t i = 0; i < n; i++) {
        s += (double)a[i] * (double)b[i];
    }
    return (float)s;
}

static int64_t dot_u8s8_scalar(const uint8_t *a, const int8_t *b, size_t n)
{
    int64_t s = 0;
    for (size_t i = 0; i < n; i++) {
        s += (int64_t)a[i] * (int64_t)b[i];
    }
    return s;
}

/* CPUID leaf 7 subleaf 0, ECX[11] = AVX512_VNNI */
static int cpu_has_avx512vnni(void)
{
    unsigned a, b, c, d;

    if (__get_cpuid_max(0, NULL) < 7) {
        return 0;
    }
    __cpuid_count(7, 0, a, b, c, d);
    return (int)((c >> 11) & 1u);
}

int main(void)
{
    __builtin_cpu_init();

    const int has_f    = __builtin_cpu_supports("avx512f");
    const int has_vnni = cpu_has_avx512vnni();

    printf("build : %s %s\n", __DATE__, __TIME__);
    printf("cpu   : avx512f=%d avx512_vnni=%d\n", has_f, has_vnni);

    float  *a  = aligned_alloc(64, N_F32 * sizeof(float));
    float  *b  = aligned_alloc(64, N_F32 * sizeof(float));
    uint8_t *ia = aligned_alloc(64, N_I8);
    int8_t *ib = aligned_alloc(64, N_I8);
    if (!a || !b || !ia || !ib) {
        fprintf(stderr, "aligned_alloc failed\n");
        return 2;
    }

    for (unsigned i = 0; i < N_F32; i++) {
        a[i] = (float)((int)(xorshift32() % 2001) - 1000) / 1000.0f;
        b[i] = (float)((int)(xorshift32() % 2001) - 1000) / 1000.0f;
    }
    for (unsigned i = 0; i < N_I8; i++) {
        ia[i] = (uint8_t)(xorshift32() & 0xFFu);                 /* 无符号 0..255 */
        ib[i] = (int8_t)((int)(xorshift32() % 255) - 127);       /* 有符号 -127..127 */
    }

    const float   ref_f32 = dot_f32_scalar(a, b, N_F32);
    const int64_t ref_i8  = dot_u8s8_scalar(ia, ib, N_I8);
    printf("ref   : f32=%.6f i8=%lld\n", ref_f32, (long long)ref_i8);

    if (!has_f) {
        printf("skip  : 当前 CPU 未暴露 AVX-512，运行检查跳过（编译本身已通过）\n");
        return 0;
    }

    int failed = 0;

    const float c_res = dot_f32_avx512(a, b, N_F32);
    const float a_res = dot_f32_avx512_asm(a, b, N_F32);
    const double rel_c = fabs((double)c_res - (double)ref_f32) / fabs((double)ref_f32);
    const double rel_a = fabs((double)a_res - (double)ref_f32) / fabs((double)ref_f32);

    printf("f32   : intrinsics=%.6f (rel %.2e) asm=%.6f (rel %.2e)\n",
           c_res, rel_c, a_res, rel_a);
    if (rel_c > 5e-3 || rel_a > 5e-3) {
        printf("fail  : float 点积与标量参考偏差过大\n");
        failed = 1;
    }

    if (has_vnni) {
        const int64_t v_res = dot_u8s8_avx512_asm(ia, ib, N_I8);
        printf("u8s8  : vnni=%lld (ref %lld)\n", (long long)v_res, (long long)ref_i8);
        if (v_res != ref_i8) {
            printf("fail  : u8*s8 点积与标量参考不一致\n");
            failed = 1;
        }
    } else {
        printf("skip  : CPU 无 AVX512_VNNI，u8*s8 用例不执行\n");
    }

    const int reps = 21;
    volatile float sink = 0.0f;
    double t0, t_scalar, t_intrin, t_asm;

    t0 = now_ms();
    for (int r = 0; r < reps; r++) {
        sink += dot_f32_scalar(a, b, N_F32);
    }
    t_scalar = now_ms() - t0;

    t0 = now_ms();
    for (int r = 0; r < reps; r++) {
        sink += dot_f32_avx512(a, b, N_F32);
    }
    t_intrin = now_ms() - t0;

    t0 = now_ms();
    for (int r = 0; r < reps; r++) {
        sink += dot_f32_avx512_asm(a, b, N_F32);
    }
    t_asm = now_ms() - t0;

    printf("time  : 1M float dot x%d scalar=%.2f ms intrinsics=%.2f ms (%.1fx) asm=%.2f ms (%.1fx)\n",
           reps, t_scalar, t_intrin, t_scalar / t_intrin, t_asm, t_scalar / t_asm);
    printf("        (sink=%.1f，防止循环被优化掉)\n", (double)sink);

    free(a);
    free(b);
    free(ia);
    free(ib);

    if (failed) {
        printf("RESULT: FAILED\n");
        return 1;
    }
    printf("RESULT: OK\n");
    return 0;
}
