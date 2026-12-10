#!/usr/bin/env bash
# Build and run the pure-asm bare-metal I/O demo.
#
# There is no OS and no syscall: output goes to the COM1 UART, input comes
# from the COM1 receive register, and storage is a raw ATA PIO sector.
#
# QEMU is fed one byte ('Z') on stdin; the kernel polls the UART and echoes it.
set -euo pipefail
cd "$(dirname "$0")"

echo "== Assemble bootstrap and kernel =="
nasm -felf32 ../baremetal/start.asm -o start.o
nasm -felf32 kernel.asm -o kernel.o

echo "== Link =="
ld -N -m elf_i386 -T ../baremetal/link.ld -o kernel.elf start.o kernel.o

echo "== Convert to raw binary =="
objcopy -O binary kernel.elf kernel.bin

echo "== Create a scratch disk (4 sectors) =="
dd if=/dev/zero of=disk.img bs=512 count=4 status=none

echo "== Run in QEMU (serial stdio; feed 'Z' as input) =="
# Feed the key after a short delay: QEMU pumps stdin from the main loop, and a
# byte written before the guest has initialized the UART can be dropped.
set +e
{ sleep 1; printf 'Z'; sleep 10; } | timeout 12 qemu-system-i386 \
    -kernel kernel.bin \
    -drive file=disk.img,format=raw,if=ide,index=0,media=disk \
    -serial stdio -display none -monitor none -no-reboot \
    > serial.out 2>&1
rc=${PIPESTATUS[1]}
set -e

if [ "$rc" -ne 0 ] && [ "$rc" -ne 124 ]; then
    echo "ERROR: QEMU exited with code $rc"
    cat serial.out
    exit "$rc"
fi

echo "== Serial output =="
cat serial.out

echo "== Checks =="
# serial_puts turns '\n' into CRLF, so normalise before matching line ends.
tr -d '\r' < serial.out > serial.norm
grep -q '^baremetal-io: no syscalls' serial.norm
grep -q '^key=Z$' serial.norm
grep -q '^ata=ok$' serial.norm
grep -q '^done$' serial.norm
rm -f serial.norm
echo "PASS: UART input/output and ATA sector read/write all worked"
