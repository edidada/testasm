NASM ?= nasm
LD   ?= ld

TARGET := io_demo
OBJ    := io_demo.o

all: $(TARGET)

$(TARGET): $(OBJ)
	$(LD) -o $@ $<

$(OBJ): io_demo.asm
	$(NASM) -f elf64 -g -F dwarf $< -o $@

test: $(TARGET)
	printf 'hello from stdin\n' > io_demo.stdin
	./$(TARGET) < io_demo.stdin > io_demo.out
	cat io_demo.out
	grep -q '^stdin: hello from stdin$$' io_demo.out
	grep -q '^file: written by NASM io_demo$$' io_demo.out
	test -f io_demo.txt
	test "$$(cat io_demo.txt)" = "written by NASM io_demo"

clean:
	rm -f $(TARGET) $(OBJ) io_demo.stdin io_demo.out io_demo.txt

.PHONY: all test clean
