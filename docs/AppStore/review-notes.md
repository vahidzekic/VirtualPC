# Notes for App Review

Paste the section below into App Store Connect → App Review Information → Notes.

---

VirtualPC is a PC emulator (Guideline 4.7) built on the open source QEMU emulator, similar to UTM SE.

- Emulation runs fully inside the app using QEMU's TCG interpreter (TCI). The app does not use JIT, does not request dynamic code signing, and does not download or execute native code. All native code ships in the reviewed binary.
- The app contains no operating systems, games or ROMs. Users provide their own installer ISO or disk image (Files app, AirDrop, or import from VirtualBox).
- Optional "Ubuntu Server" template: when the user taps it, the app downloads the official Ubuntu cloud disk image directly from Canonical (https://cloud-images.ubuntu.com), verifies its SHA-256 checksum and boots it inside the emulator. This software runs only inside the emulated machine and cannot change the app's features or access iOS APIs.
- No account or sign-in is needed. No data is collected.
- Local network permission: used only for port forwarding, so a computer on the same Wi-Fi can connect to the VM (for example SSH to phone port 2222).

How to test quickly (about 2 minutes, no downloads):
1. Tap + → New VM, keep the defaults (ARM64, 1 GB) and tap Create.
2. Open the VM and tap Start. With no disk or ISO attached the UEFI firmware starts and shows its shell on the serial console. This shows the emulator running.

Full test (needs ~600 MB download and 5 to 10 minutes of emulation):
1. Tap + → "Ubuntu Server in a few taps", then Create. The app downloads Ubuntu and starts it.
2. When the console prints "cloud-init finished", the app shows the SSH command (user and password are shown on screen).

Source code (GPL v2): https://github.com/vahidzekic/VirtualPC
