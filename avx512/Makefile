CC      ?= gcc
CFLAGS  ?= -O2 -Wall -Wextra -std=c11
SIMD    ?= -mavx512f -mavx512dq -mavx512bw -mavx512vl -mavx512vnni -mfma

TARGET  := avx512_demo
OBJS    := main.o dot_c.o dot_asm.o

all: $(TARGET) $(TARGET)-static

# 驱动与标量参考：不带 AVX-512 标志，避免提前生成 512 位指令
main.o: main.c
	$(CC) $(CFLAGS) -c $< -o $@

dot_c.o: dot_c.c
	$(CC) $(CFLAGS) $(SIMD) -c $< -o $@

dot_asm.o: dot_asm.S
	$(CC) $(SIMD) -c $< -o $@

$(TARGET): $(OBJS)
	$(CC) $(OBJS) -o $@

# 静态链接版：拷到 glibc 较旧的发行版（如 WSL 里的 Ubuntu）也能直接跑
$(TARGET)-static: $(OBJS)
	$(CC) $(OBJS) -static -o $@

# 不依赖 CPU 的构建产物校验：确认 512 位指令确实被生成
check: $(TARGET)
	@echo "zmm 指令条数  : $$(objdump -d $(TARGET) | grep -c zmm)"
	@echo "VNNI 指令条数 : $$(objdump -d $(TARGET) | grep -c vpdpbusd)"
	@test "$$(objdump -d $(TARGET) | grep -c zmm)" -gt 0
	@test "$$(objdump -d $(TARGET) | grep -c vpdpbusd)" -gt 0

run: $(TARGET)
	./$(TARGET)

clean:
	rm -f $(TARGET) $(TARGET)-static $(OBJS)

.PHONY: all check run clean static
