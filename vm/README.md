# VirtualPC guest images (aarch64)

Prepared 2026-11-22 on a MacBook Air M1 with Homebrew QEMU 11.1.3.

## Files

| File | Size (bytes) | sha256 | Notes |
|---|---|---|---|
| `ubuntu.qcow2` | 616,562,848 (10 GiB virtual) | `cf2460ee146fd3e11a24f1a5efa6bb5d9f00237d87e618bdde3ec3fec22131a3` | Ubuntu 24.04.5 LTS server cloud image (noble/current, arm64), resized to 10G. **Never booted**, so cloud-init runs fresh on first boot. |
| `seed.iso` | 921,600 | `ad17e0c734dce803c1a400fc9fd80926564e189a8d3ef74987175eacb4d07bb1` | cloud-init NoCloud seed, volume label `CIDATA`. Sources in `seed/`. |
| `edk2-aarch64-code.fd` | 67,108,864 | `47765fe344818cbc464b1c14ae658fb4b854f5c2ceffa982411731eb4865594d` | UEFI firmware from `$(brew --prefix qemu)/share/qemu/`. |
| `alpine-virt-3.24.4-aarch64.iso` | 93,464,576 | `cf88d8ba67389d20d9ed307366b52e487c15d7d3ee3233b62b95f709daa1d430` | Alpine 3.24.4 "virt" ISO. |
| `vmlinuz-virt` | 10,412,544 | `cd05fed9e617b5df93dc62ece9b78c422fd94e9b432a2f7c092714b139d5eef4` | Alpine 3.24.4 kernel 6.18.60-0-virt. Netboot copy and ISO copy are identical. |
| `initramfs-virt` | 9,404,792 | `189402937646965374ef2df5d37f76467135179ae168c88175df2fe3e264a0b0` | **Netboot** initramfs. It needs Internet (`alpine_repo=`/`modloop=`) and cannot mount the ISO. |
| `initramfs-virt-iso` | 10,167,867 | `a0aca3b06df6b029711099e78cf01635f53331754d14af608f87bf9254630bac` | initramfs taken from the ISO's `/boot`. **Works offline** with the ISO attached. |
| `seed/user-data`, `seed/meta-data` | small | | cloud-init sources for `seed.iso` |
| `scripts/*.sh` | small | | The validated command lines below, as scripts |

Verification:
- The Ubuntu `.img` matched `SHA256SUMS` from cloud-images.ubuntu.com (`50e24e1f…348e`).
- The Alpine ISO and the netboot tarball matched their published `.sha256` files.
- Alpine does not publish per-file checksums for the netboot `vmlinuz-virt` and `initramfs-virt`. They were checked against copies taken from the verified `alpine-netboot-3.24.4-aarch64.tar.gz`, and they match.

UEFI vars: the image boots with `-bios edk2-aarch64-code.fd` and no vars store, so no vars file is required. To keep persistent UEFI variables, use pflash instead:

```
-drive if=pflash,format=raw,readonly=on,file=edk2-aarch64-code.fd
-drive if=pflash,format=raw,file=vars.fd
```

Create `vars.fd` by copying `$(brew --prefix qemu)/share/qemu/edk2-arm-vars.fd` (64 MiB, all zeros), or with `truncate -s 64m vars.fd`. It is not included here, to save space.

## Login

- Ubuntu: user `vahid`, password `virtualpc`.
  - `vahid` has passwordless sudo and is in the `adm` and `sudo` groups.
  - SSH password auth is on. Hostname is `ubuntu-vm`.
  - No SSH keys were found in `~/.ssh/*.pub` on the Mac, so no `ssh_authorized_keys` are set.
- Alpine live: user `root`, no password.

## Ubuntu: command lines that worked

Mac with HVF. cloud-init finished in about 18 s, and SSH worked:

```
qemu-system-aarch64 -M virt,highmem=off -accel hvf -cpu host -smp 2 -m 2048 \
  -bios edk2-aarch64-code.fd \
  -drive if=virtio,format=qcow2,file=ubuntu.qcow2 \
  -drive if=virtio,format=raw,readonly=on,file=seed.iso \
  -netdev user,id=n0,hostfwd=tcp::2222-:22 -device virtio-net-pci,netdev=n0 \
  -nographic
```

TCG, the same mode iOS uses. cloud-init finished in about 89 s on the M1, and SSH worked:

```
qemu-system-aarch64 -M virt,highmem=off -accel tcg,thread=multi -cpu max -smp 2 -m 2048 \
  -bios edk2-aarch64-code.fd \
  -drive if=virtio,format=qcow2,file=ubuntu.qcow2 \
  -drive if=virtio,format=raw,readonly=on,file=seed.iso \
  -netdev user,id=n0,hostfwd=tcp::2222-:22 -device virtio-net-pci,netdev=n0 \
  -nographic
```

Notes on these runs:
- Serial console is ttyAMA0. The serial getty is enabled, and you get a `ubuntu-vm login:` prompt.
- Tests ran on a throwaway qcow2 overlay (`qemu-img create -f qcow2 -b ubuntu.qcow2 -F qcow2 test.qcow2`), which was then deleted. `ubuntu.qcow2` itself was never booted.
- Clean shutdown: `sudo systemctl poweroff`.
- Connect with `ssh -p 2222 vahid@localhost`.
- The serial log ends with `VIRTUALPC cloud-init finished after N seconds` when first boot is done.

## Alpine: direct kernel boot (login prompt on serial confirmed)

Offline, using the ISO initramfs and the ISO. Reached the login prompt in about 6 s with HVF and about 14 s with TCG:

```
qemu-system-aarch64 -M virt,highmem=off -accel tcg,thread=multi -cpu max -smp 2 -m 1024 \
  -kernel vmlinuz-virt -initrd initramfs-virt-iso \
  -append "console=ttyAMA0 modules=loop,squashfs,sd-mod,usb-storage" \
  -drive if=virtio,format=raw,readonly=on,file=alpine-virt-3.24.4-aarch64.iso \
  -netdev user,id=n0 -device virtio-net-pci,netdev=n0 \
  -nographic
```

Netboot, using the netboot initramfs. This needs Internet in the guest. Reached the login prompt in about 18 s with HVF and about 22 s with TCG:

```
qemu-system-aarch64 -M virt,highmem=off -accel tcg,thread=multi -cpu max -smp 2 -m 1024 \
  -kernel vmlinuz-virt -initrd initramfs-virt \
  -append "console=ttyAMA0 ip=dhcp alpine_repo=https://dl-cdn.alpinelinux.org/alpine/v3.24/main modloop=https://dl-cdn.alpinelinux.org/alpine/v3.24/releases/aarch64/netboot-3.24.4/modloop-virt" \
  -netdev user,id=n0 -device virtio-net-pci,netdev=n0 \
  -nographic
```

The netboot `initramfs-virt` with the ISO attached and no network args does **not** work. It drops to the emergency shell with "Mounting boot media: failed". Use `initramfs-virt-iso` for offline boot.

For HVF on the Mac, replace `-accel tcg,thread=multi -cpu max` with `-accel hvf -cpu host`.

## Notes for iOS (VirtualPC)

- **Acceleration:** iOS has no HVF, so use `-accel tcg,thread=multi -cpu max`. Do not use `-cpu host`, which needs HVF or KVM.
- **Memory:** `-m 2048` is recommended on iPhone. Alpine is fine with 512 to 1024 MB.
- **Machine type:** keep `-M virt,highmem=off`, which keeps all MMIO and RAM below 4 GB.
- **First Ubuntu boot is slow under TCG:** about 90 s on an M1 Mac, and probably several minutes on a phone. Attach `seed.iso` on that first boot. It is harmless to keep attached afterwards, because the instance-id is unchanged and cloud-init won't redo per-instance setup.
- **SSH from a Mac on the same Wi-Fi:** `hostfwd=tcp::2222-:22` binds on all interfaces, so use `ssh -p 2222 vahid@<iphone-ip>`. The iOS app must be in the foreground, and iOS may ask for Local Network permission.
- **Writing to the disk:** `ubuntu.qcow2` is written to on use. To reset, keep a pristine copy, or run from an overlay (`-b ubuntu.qcow2 -F qcow2`).
- **Firmware:** `edk2-aarch64-code.fd` is 64 MiB, padded for pflash. With `-bios` it can be used as-is.
