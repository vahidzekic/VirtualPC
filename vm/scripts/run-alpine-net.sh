#!/bin/sh
# usage: run-alpine-net.sh hvf|tcg   (needs Internet; uses netboot kernel+initramfs)
cd ~/qemu-ios/images
if [ "$1" = hvf ]; then ACC="-accel hvf -cpu host"; else ACC="-accel tcg,thread=multi -cpu max"; fi
R=https://dl-cdn.alpinelinux.org/alpine/v3.24
exec qemu-system-aarch64 -M virt,highmem=off $ACC -smp 2 -m 1024 \
  -kernel vmlinuz-virt -initrd initramfs-virt \
  -append "console=ttyAMA0 ip=dhcp alpine_repo=$R/main modloop=$R/releases/aarch64/netboot-3.24.4/modloop-virt" \
  -netdev user,id=n0 -device virtio-net-pci,netdev=n0 \
  -nographic
