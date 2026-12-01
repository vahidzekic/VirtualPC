<p align="center">
  <img src="assets/banners/readme-banner.png" alt="VirtualPC: real virtual machines, running on your iPhone" width="100%">
</p>

<p align="center">
  <img alt="Platform" src="https://img.shields.io/badge/platform-iOS%2017%2B-7C5CFF?style=flat-square&logo=apple&logoColor=white">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-5.10-F05138?style=flat-square&logo=swift&logoColor=white">
  <img alt="UI" src="https://img.shields.io/badge/UI-SwiftUI-22D3EE?style=flat-square">
  <img alt="Engine" src="https://img.shields.io/badge/engine-QEMU-FF6600?style=flat-square&logo=qemu&logoColor=white">
  <img alt="Status" src="https://img.shields.io/badge/status-early%20development-orange?style=flat-square">
</p>

<p align="center">
  <b>VirtualPC</b> creates, runs and manages full virtual machines directly on the iPhone, powered by QEMU.<br>
  Boot Ubuntu Server on your phone, then SSH into it from your Mac.
</p>

---

## Contents

- [Highlights](#highlights)
- [Screens](#screens)
- [Built for foldables](#built-for-foldables)
- [How it works](#how-it-works)
- [Requirements](#requirements)
- [Getting started](#getting-started)
- [Your first VM: Ubuntu Server over SSH](#your-first-vm-ubuntu-server-over-ssh)
- [Project layout](#project-layout)
- [Roadmap](#roadmap)
- [Brand assets](#brand-assets)
- [Credits](#credits)

## Highlights

| | |
|---|---|
| 🖥️ **Real VMs** | Full system emulation with QEMU (`aarch64` first, `x86_64` later), qcow2 disks and ISO boot. |
| ⚡ **JIT when available** | Uses TCG with JIT for near-native speed when the app is launched with a debugger (StikDebug), and falls back to the TCI interpreter otherwise. |
| 🔌 **SSH from your Mac** | Built-in port forwarding (for example phone `2222` → VM `22`). The app shows the exact `ssh` command to copy. |
| 📦 **One-tap templates** | "Ubuntu Server in a few taps": downloads the official cloud image, creates your user and opens SSH on port 2222. |
| 🌙 **Keeps running** | Optional background mode so the VM keeps serving while you switch apps. |
| 📱 **Adaptive layout** | One column on a phone, list and VM side by side on large and unfolded screens. |

## Screens

<p align="center">
  <img src="assets/banners/screens-showcase.png" alt="VM list, new VM form and live console" width="100%">
</p>

| VM list | New VM | Live console |
|:---:|:---:|:---:|
| <img src="assets/screenshots/list.png" width="240" alt="VM list"> | <img src="assets/screenshots/create.png" width="240" alt="New VM form"> | <img src="assets/screenshots/detail.png" width="240" alt="VM console"> |
| See every machine and the JIT status at a glance. | Start from the Ubuntu template, pick CPU, RAM, disk and ports. | Watch the boot log and copy the ready-made `ssh` command. |

> The images above are design renders that follow the current SwiftUI screens. They will be replaced with device screenshots as features land.

## Built for foldables

VirtualPC is designed first for the foldable iPhone. Folded, it is a single column. Unfolded or in landscape, the VM list and the running machine sit side by side, and the console gets the full height.

<p align="center">
  <img src="assets/banners/foldable-split-view.png" alt="Split view on an unfolded phone" width="100%">
</p>

## How it works

```mermaid
flowchart LR
    subgraph iPhone["iPhone (VirtualPC.app)"]
        UI["SwiftUI<br/>VM list · editor · console"] --> Engine["VMEngineManager"]
        Engine --> Runner["QEMURunner<br/>dlopen libqemu-*-softmmu"]
        JIT["JITManager<br/>StikDebug · TXM"] -. enables .-> Runner
        Runner --> Disk[("qcow2 disk<br/>+ ISO")]
        Runner --> Net["slirp user network<br/>hostfwd 2222 → 22"]
    end
    Mac["💻 Mac on the same Wi-Fi"] -- "ssh -p 2222 ubuntu@phone-ip" --> Net
```

- **App (`app/`)**: SwiftUI, generated with XcodeGen. Without the `WITH_QEMU` flag it runs a simulated engine, so the UI can be developed in the Simulator.
- **Engine (`qemu/`)**: QEMU built for iOS arm64 (based on UTM's build scripts), shipped as `libqemu-aarch64-softmmu.dylib` and loaded at runtime.
- **JIT**: on current iOS versions JIT is only available when a debugger attaches. See `docs/JIT-iPhone-Duo.md` for the StikDebug flow.

## Requirements

| | |
|---|---|
| Device | iPhone or iPad with iOS 17 or later. Primary target: the foldable iPhone (iPhone19,4). |
| Mac | Apple silicon recommended, Xcode 16 or later, [XcodeGen](https://github.com/yonaskolb/XcodeGen). |
| Signing | A free or paid Apple developer account for sideloading. |
| JIT (optional) | [StikDebug](https://github.com/StephenDev0/StikDebug) on the device for full speed. |

## Getting started

```sh
git clone https://github.com/vahidzekic/VirtualPC.git
cd VirtualPC/app
brew install xcodegen
xcodegen generate
open VirtualPC.xcodeproj
```

Select your team under **Signing & Capabilities**, choose your device and press **Run**.

### Building QEMU for iOS

```sh
brew install meson ninja pkg-config bison flex gettext nasm cmake glib
cd qemu && git clone --depth 1 https://github.com/utmapp/UTM.git
UTM/Scripts/build_dependencies.sh -p ios -a arm64      # JIT build
UTM/Scripts/build_dependencies.sh -p ios-tci -a arm64  # TCI fallback (no JIT)
```

The app's `QEMURunner.swift` expects `Frameworks/libqemu-aarch64-softmmu.dylib` exporting `qemu_init` and `qemu_main_loop`. Built libraries are not committed. Once they are in place, add `WITH_QEMU` to `SWIFT_ACTIVE_COMPILATION_CONDITIONS` in `app/project.yml`.

## Your first VM: Ubuntu Server over SSH

The quickest way takes a few taps and no installer:

1. In VirtualPC tap **+**, then **Ubuntu Server u par klikova** (Ubuntu Server in a few taps).
2. Pick Ubuntu 24.04 or 22.04, set a user name and password (default `ubuntu` / `virtualpc`) and optionally paste your Mac's SSH public key (`pbcopy < ~/.ssh/id_ed25519.pub`).
3. Tap **Napravi** (Create). The app downloads the official Ubuntu Server ARM64 cloud image from cloud-images.ubuntu.com (about 600 MB, verified against `SHA256SUMS` and cached for the next VM), builds a cloud-init seed on the phone and starts the VM with port forward **2222 → 22**.
4. When the console prints `VIRTUALPC cloud-init finished`, the VM screen shows **SSH je spreman** (SSH is ready). On your Mac, on the same Wi-Fi network:

   ```sh
   ssh -p 2222 ubuntu@<phone-ip>
   ```

   The exact command, with the phone's IP, is shown on the VM screen with a **Kopiraj** (Copy) button.

The first boot without JIT takes several minutes, later boots are faster. The disk is a 16 GB qcow2 overlay on top of the cloud image, and cloud-init grows the root partition to fill it.

Prefer the classic installer? Use **Šablon: Ubuntu Server iz ISO-a** (Ubuntu Server from ISO) on the **Nova VM** screen, pick the Ubuntu Server ARM64 ISO and install from the console.

## Project layout

```
.
├── app/                    SwiftUI app (XcodeGen: project.yml, project-ui.yml)
│   └── VirtualPC/
│       ├── App/            app entry point
│       ├── Engine/         VM engine, QEMU runner and arguments, networking
│       ├── Models/         VM configuration
│       ├── Storage/        VM store, qcow2 disk images
│       ├── Views/          SwiftUI screens
│       └── Assets.xcassets app icon, accent color, launch screen
├── qemu/                   QEMU for iOS build scripts and patches
├── docs/                   guides (JIT on the iPhone, etc.)
└── assets/                 logo, icons, banners and README images
```

## Roadmap

- [x] SwiftUI VM manager with adaptive split layout
- [x] qcow2 disks, ISO import, Ubuntu Server template
- [x] Ubuntu Server in a few taps (cloud image + cloud-init seed made on the phone)
- [x] Port forwarding and SSH command helper
- [ ] QEMU iOS build linked into the app
- [ ] JIT through StikDebug on iOS 27 (TXM)
- [ ] Interactive serial console input
- [ ] Graphical display (VNC / SPICE)
- [ ] App Store build without JIT (TCI)

## Brand assets

All brand files live in [`assets/`](assets). The symbol is an unfolded phone: the left panel is the host, the right panel is the virtual machine with a terminal prompt.

| Light | Dark | Tinted |
|:---:|:---:|:---:|
| <img src="assets/icon/AppIcon-1024.png" width="128" alt="App icon"> | <img src="assets/icon/AppIcon-Dark-1024.png" width="128" alt="Dark app icon"> | <img src="assets/icon/AppIcon-Tinted-1024.png" width="128" alt="Tinted app icon"> |

<p>
  <img src="assets/logo/virtualpc-wordmark-dark.png" height="56" alt="VirtualPC wordmark for dark backgrounds">
  &nbsp;&nbsp;
  <img src="assets/logo/virtualpc-wordmark-light.png" height="56" alt="VirtualPC wordmark for light backgrounds">
</p>

| Color | Hex | Use |
|---|---|---|
| Night | `#0A0D24` → `#1A2150` | icon and banner background, launch screen |
| Violet | `#7C5CFF` | gradient start |
| Cyan | `#22D3EE` | gradient end |
| Accent (light / dark) | `#6248F5` / `#8F7DFF` | app tint (`AccentColor`) |

Typography: **Inter Display** for the wordmark and headings, SF Pro inside the app.

| File | Purpose |
|---|---|
| `assets/logo/virtualpc-icon.svg` | master app icon (vector) |
| `assets/logo/virtualpc-glyph.svg`, `-mono.svg` | symbol without background |
| `assets/logo/virtualpc-wordmark-{dark,light}.png` | symbol + name |
| `assets/icon/` | 1024 px icons (light, dark, tinted) and every legacy iOS size in `ios/` |
| `assets/banners/github-social-preview.png` | 1280×640 GitHub social preview |
| `assets/banners/readme-banner.png` | this README's header |

## Credits

- [QEMU](https://www.qemu.org) (GPLv2), the emulator that does the real work.
- [UTM](https://github.com/utmapp/UTM), whose iOS build scripts and research made QEMU on iOS practical.
- [StikDebug](https://github.com/StephenDev0/StikDebug), for enabling JIT on modern iOS.

## License

VirtualPC is free software, licensed under the [GNU General Public License v2](LICENSE) (the same license as QEMU, which it embeds). Copyright © 2026 Vahid Zekic.
Third-party components keep their own licenses: QEMU (GPLv2), UTM build scripts (Apache 2.0), GLib/pixman/libslirp and other dependencies (LGPL/MIT/BSD).

[Privacy Policy](https://vahidzekic.github.io/VirtualPC/privacy.html) · [Support](https://vahidzekic.github.io/VirtualPC/support.html)

<p align="center"><sub>Made by Vahid Zekic.</sub></p>
