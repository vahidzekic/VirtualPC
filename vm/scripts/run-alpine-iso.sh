#!/bin/sh
# usage: run-alpine-iso.sh hvf|tcg (tcg = what iOS uses)
cd ~/qemu-ios/images
if [ "$1" = hvf ]; then ACC="-accel hvf -cpu host"; else ACC="-accel tcg,thread=multi -cpu max"; fi
exec qemu-system-aarch64 -M virt,highmem=off $ACC -smp 2 -m 1024 \
  -kernel vmlinuz-virt -initrd initramfs-virt-iso \
  -append "console=ttyAMA0 modules=loop,squashfs,sd-mod,usb-storage" \
  -drive if=virtio,format=raw,readonly=on,file=alpine-virt-3.24.4-aarch64.iso \
  -netdev user,id=n0 -device virtio-net-pci,netdev=n0 \
  -nographic
