#!/bin/sh
cd ~/qemu-ios/images
exec qemu-system-aarch64 -M virt,highmem=off -accel tcg,thread=multi -cpu max -smp 2 -m 2048 \
  -bios edk2-aarch64-code.fd \
  -drive if=virtio,format=qcow2,file=ubuntu.qcow2 \
  -drive if=virtio,format=raw,readonly=on,file=seed.iso \
  -netdev user,id=n0,hostfwd=tcp::2222-:22 -device virtio-net-pci,netdev=n0 \
  -nographic
