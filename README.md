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
