<p align="center">
  <img src="assets/banners/readme-banner.png" alt="VirtualPC: real virtual machines, running on your iPhone" width="100%">
</p>

<p align="center">
  <img src="assets/icon/AppIcon-1024.png" width="112" alt="VirtualPC app icon">
</p>

<h3 align="center">Real virtual machines, running on your iPhone and iPad.</h3>

<p align="center">
  <a href="LICENSE"><img alt="License: GPL v2" src="https://img.shields.io/badge/license-GPLv2-7C5CFF?style=flat-square"></a>
  <img alt="Platform" src="https://img.shields.io/badge/platform-iOS%20%7C%20iPadOS%2017%2B-6248F5?style=flat-square&logo=apple&logoColor=white">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-5.10-F05138?style=flat-square&logo=swift&logoColor=white">
  <img alt="SwiftUI" src="https://img.shields.io/badge/UI-SwiftUI-22D3EE?style=flat-square">
  <img alt="Engine" src="https://img.shields.io/badge/engine-QEMU-FF6600?style=flat-square&logo=qemu&logoColor=white">
  <br>
  <img alt="Guests" src="https://img.shields.io/badge/guests-ARM64%20%C2%B7%20x86__64%20%C2%B7%20i386-1A2150?style=flat-square">
  <img alt="Sideload build" src="https://img.shields.io/badge/sideload-JIT%20via%20StikDebug-2EA043?style=flat-square">
  <img alt="App Store build" src="https://img.shields.io/badge/App%20Store-no%20JIT%20(TCI)-0A0D24?style=flat-square&logo=appstore&logoColor=white">
  <a href="https://github.com/vahidzekic/VirtualPC/actions/workflows/transfer-tests.yml"><img alt="Transfer tests" src="https://img.shields.io/github/actions/workflow/status/vahidzekic/VirtualPC/transfer-tests.yml?branch=main&label=transfer%20tests&style=flat-square"></a>
</p>

<p align="center">
  <b>VirtualPC</b> creates, runs and manages full virtual machines directly on iOS, powered by <a href="https://www.qemu.org">QEMU</a>.<br>
  Set up Ubuntu Server in a few taps and SSH into it from your Mac, boot a classic Windows 98 PC with sound,<br>
  or bring a machine over from VirtualBox. No Mac, cloud or jailbreak needed to run it.
</p>

<p align="center">
  <a href="#getting-the-app">Get the app</a> ·
  <a href="#quick-start-ubuntu-server-in-a-few-taps">Quick start</a> ·
  <a href="#building-from-source">Build from source</a> ·
  <a href="#roadmap">Roadmap</a> ·
  <a href="https://vahidzekic.github.io/VirtualPC/support.html">Support</a>
</p>

---

## Contents

- [Highlights](#highlights)
- [Screenshots](#screenshots)
- [Getting the app](#getting-the-app)
  - [Sideload with JIT vs App Store](#sideload-with-jit-vs-app-store)
- [Features in detail](#features-in-detail)
  - [Supported guests and hardware profiles](#supported-guests-and-hardware-profiles)
  - [Display, keyboard and mouse](#display-keyboard-and-mouse)
  - [Sound](#sound)
  - [Pause, saved state and snapshots](#pause-saved-state-and-snapshots)
  - [Import and export (VirtualBox, OVA, VDI, VMDK)](#import-and-export-virtualbox-ova-vdi-vmdk)
  - [Networking and SSH](#networking-and-ssh)
- [Quick start: Ubuntu Server in a few taps](#quick-start-ubuntu-server-in-a-few-taps)
- [Other guides](#other-guides)
- [How it works](#how-it-works)
- [Building from source](#building-from-source)
- [Tests](#tests)
- [Project layout](#project-layout)
- [Roadmap](#roadmap)
- [FAQ](#faq)
- [Brand assets](#brand-assets)
- [Contributing](#contributing)
- [License](#license)
- [Credits](#credits)

## Highlights

| | |
|---|---|
| 🖥️ **Real virtual machines** | Full system emulation with QEMU: processor, memory, disk, network, display and sound. ARM64 guests, plus x86 (32-bit and 64-bit) for Linux, DOS and classic Windows. |
| ⚡ **JIT when you can, interpreter when you can't** | The sideloaded build runs QEMU's TCG with JIT through [StikDebug](https://github.com/StephenDev0/StikDebug). The App Store build uses the TCI interpreter, the same approach Apple approved for UTM SE. |
| 🐧 **Ubuntu Server in a few taps** | Downloads the official Ubuntu cloud image, checks its SHA256, creates your user on the phone and opens SSH. No installer to click through. |
| 🖼️ **Live display** | Built-in VNC client with touch or trackpad mouse, pinch to zoom, full screen, hardware keyboard and sticky Ctrl, Alt and Shift. |
| 🔊 **Guest sound** | A native iOS audio backend for QEMU (RemoteIO), so a Sound Blaster 16, AC'97 or Intel HDA guest plays through the iPhone speaker. |
| 💾 **Snapshots and saved state** | Pause, resume, save the whole machine and continue later, and take named qcow2 snapshots you can roll back to. |
| 📦 **Import and export** | Bring machines from VirtualBox (OVA, OVF, VBOX, VDI, VMDK, including snapshot chains) and share your own as a single `.vpcvm` file through Files or AirDrop. |
| 🔌 **SSH from your Mac** | Built-in NAT with port forwarding (phone `2222` → guest `22`). The app shows the exact `ssh` command with the phone's IP. |
| 📱 **Made for big screens** | One column on a phone, list and running machine side by side on iPad and on unfolded foldable iPhones. |
| 🔒 **Private by design** | No accounts, no analytics, no ads. Your machines stay on your device. |

## Screenshots

<p align="center">
  <img src="assets/banners/screens-showcase.png" alt="VM list, new VM form and live console" width="100%">
</p>

Design renders of the main screens:

| VM list | New VM | Live console |
|:---:|:---:|:---:|
| <img src="assets/screenshots/list.png" width="240" alt="VM list"> | <img src="assets/screenshots/create.png" width="240" alt="New VM form"> | <img src="assets/screenshots/detail.png" width="240" alt="VM console"> |
| Every machine and the JIT status at a glance. | Pick a template, CPU, RAM, disk and forwarded ports. | Watch the boot log and copy the ready-made `ssh` command. |

### The app today

Real screenshots of the current build, taken in the iOS Simulator on the foldable iPhone window and on a 13" iPad. The interface is in Serbian for now (English localization is on the roadmap), and Simulator builds don't embed QEMU, so the display area shows a placeholder instead of a guest screen.

| VM list | Windows 98 (x86) display | Import from VirtualBox | Export to OVA |
|:---:|:---:|:---:|:---:|
| <img src="assets/screenshots/sim/01-vm-list.png" width="200" alt="VM list with JIT status"> | <img src="assets/screenshots/sim/03-x86-win98-display-portrait.png" width="200" alt="Windows 98 VM with display, sticky keys and pause"> | <img src="assets/screenshots/sim/06-import-virtualbox-disk.png" width="200" alt="Import sheet for a VirtualBox disk"> | <img src="assets/screenshots/sim/08-export-ova.png" width="200" alt="Export finished, share the OVA"> |
| Machines, state and JIT status | Screen/console switch, Ctrl/Alt/Shift, pause and stop | Architecture, CPU, RAM and hardware profile are read from the VM | Share through Files or AirDrop, open in VirtualBox |

| Unfolded / landscape split view | iPad, dark mode |
|:---:|:---:|
| <img src="assets/screenshots/sim/02-x86-win98-display-split.png" width="420" alt="Split view: list and Windows 98 display"> | <img src="assets/screenshots/sim/14-ipad-dark-win98-display.png" width="300" alt="iPad dark mode with Windows 98 details and full key bar"> |


### Built for foldables and iPad

Folded, VirtualPC is a single column. Unfolded, in landscape or on iPad, the VM list and the running machine sit side by side and the display or console gets the full height.

<p align="center">
  <img src="assets/banners/foldable-split-view.png" alt="Split view on an unfolded phone" width="100%">
</p>

## Getting the app

VirtualPC comes in two flavours built from the same source. They differ only in how QEMU executes guest code.

### Sideload with JIT vs App Store

| | **Sideload build** (Debug) | **App Store build** (Release) |
|---|---|---|
| CPU emulation | QEMU TCG **with JIT** (falls back to TCI if JIT is off) | QEMU **TCI** interpreter only |
| Speed | Fast. Usable for x86 desktops like Windows 98 | Several times slower. Best for Linux servers, DOS and light guests |
| How to install | Build with Xcode and your own Apple ID, or install an IPA with a sideloading tool | App Store (coming with 1.0.0) |
| JIT setup | [StikDebug](https://github.com/StephenDev0/StikDebug) attaches and enables JIT (iOS 17+, TXM devices on iOS 26/27 use its universal script) | Not needed |
| Background running | Optional, keeps a VM serving while you use other apps | Off (follows App Store guideline 2.5.4) |
| Compilation flags | default | `NO_JIT`, StikDebug bridge removed, `stikdebug` URL scheme and background audio stripped from Info.plist |

The JIT walkthrough for current iOS versions, including the TXM devices, is in [`docs/JIT-iPhone-Duo.md`](docs/JIT-iPhone-Duo.md). Without JIT the sideload build still works. It just uses the same interpreter as the App Store build.

> **Note:** VirtualPC does not include any operating system. You supply the ISOs and disk images you run, and you are responsible for having the right to use them (for example a Windows license).

## Features in detail

### Supported guests and hardware profiles

| Architecture | QEMU target | Typical guests | Notes |
|---|---|---|---|
| **ARM64** (`aarch64`) | `virt`, UEFI (EDK2) | Ubuntu Server, Debian, Alpine | Fastest on the iPhone. Uses virtio disk and network. |
| **x86 64-bit** (`x86_64`) | `q35` or `pc` | Linux, FreeDOS, modern 64-bit systems | Slower, needs JIT for graphical desktops. |
| **x86 32-bit** (`i386`) | `pc` (i440FX) | Windows 95/98/ME, Windows 2000/XP, DOS | Uses one of the classic hardware profiles below. |

When you create an x86 machine you pick a hardware profile, so the guest finds drivers for everything out of the box:

| Profile | Disk / CD | Graphics | Network | Sound | Use for |
|---|---|---|---|---|---|
| **Modern (virtio)** · `q35` | virtio | std VGA (ramfb on ARM64), USB tablet | virtio-net | Intel HDA | Linux, modern systems |
| **Classic PC, Win9x** · `pc`, Pentium II | IDE | Cirrus Logic 5446, PS/2 mouse | NE2000 PCI | Sound Blaster 16 | Windows 95/98/ME, DOS games |
| **Windows 2000/XP** · `pc`, Pentium III | IDE | Cirrus Logic 5446, USB tablet | RTL8139 | AC'97 | Windows 2000 and XP |

Machines can boot from an ISO, a qcow2 disk, or both, and use either a **serial console** (headless servers) or a **graphical display**.

### Display, keyboard and mouse

QEMU renders the guest screen into a VNC server on a private Unix socket, and the app draws it with its own small VNC client ([`app/VirtualPC/Display/`](app/VirtualPC/Display)), bypassing SwiftUI for every frame.

- **Two mouse modes:** *direct* (tap exactly where you want to click, for guests with a USB tablet such as Windows XP or Linux) and *touchpad* (for PS/2 mice such as Windows 98: drag to move, tap to click, two-finger tap for right click, hold then drag to drag, two-finger swipe to scroll).
- **Pinch to zoom** and pan, plus a full-screen mode.
- **Keyboard:** the on-screen keyboard or any hardware keyboard, with sticky **Ctrl**, **Alt** and **Shift**, and a toolbar for Esc, Tab, arrows, F1 to F12, Start and Ctrl+Alt+Del.
- **Serial console** with live boot log for headless machines.

### Sound

VirtualPC adds a native iOS audio driver to QEMU ([`qemu/patches/qemu-ios-coreaudio.patch`](qemu/patches/qemu-ios-coreaudio.patch)). It plays through AudioUnit RemoteIO, so sound works even when the VM's screen is closed, mixes with other audio, and recovers after a phone call or Siri. A mute button sits on the VM screen. Older QEMU builds fall back to streaming audio over VNC. Details in [`docs/Audio.md`](docs/Audio.md).

### Pause, saved state and snapshots

- **Pause and resume** a running machine instantly.
- **Save state:** stop a machine with its RAM written into the disk, and resume exactly where you left off on the next start.
- **Snapshots:** named qcow2 internal snapshots (taken through QMP), with restore and delete. Snapshots deleted while a VM is stopped are cleaned up on its next start.

### Import and export (VirtualBox, OVA, VDI, VMDK)

The transfer code ([`app/VirtualPC/Transfer/`](app/VirtualPC/Transfer)) is pure Swift plus zlib, with no QEMU tools needed on the device.

| Direction | Formats |
|---|---|
| **Import** | `.vpcvm` (VirtualPC), VirtualBox `.ova`, `.ovf`, `.vbox`, disks `.vdi`, `.vmdk` (sparse, stream-optimized, flat and split), `.qcow2` and raw `.img`, including VirtualBox differencing-disk snapshot chains |
| **Export** | `.vpcvm` for another iPhone or iPad, or `.ova` for VirtualBox |

On import VirtualPC reads the VM's CPU, RAM, architecture and NAT port forwards, converts the disk to a sparse qcow2 (empty space is not copied), and lowers RAM if the machine asks for more than the device can give. Open a file from Files, AirDrop or the share sheet, or use **Import** in the app.

### Networking and SSH

Every machine gets user-mode NAT networking (libslirp) with outbound internet. Add port forwards to reach services inside the guest from other devices on the same Wi-Fi. Phone ports above 1024 are forwarded to any guest port, for example `2222 → 22` for SSH or `8080 → 80` for a web server. The VM screen shows the phone's current IP and a copy-ready `ssh` command.

## Quick start: Ubuntu Server in a few taps

<img align="right" src="assets/screenshots/create.png" width="220" alt="New VM screen">

1. Tap **+** and choose **Ubuntu Server in a few taps**.
2. Pick **Ubuntu 24.04 LTS** or **22.04 LTS**, set a user name and password, and optionally paste your Mac's SSH public key (`pbcopy < ~/.ssh/id_ed25519.pub`).
3. Tap **Create**. VirtualPC downloads the official ARM64 cloud image from `cloud-images.ubuntu.com` (about 600 MB), verifies it against `SHA256SUMS`, caches it for the next VM, builds a cloud-init seed ISO on the phone and starts the machine with port forward **2222 → 22**.
4. When the console prints `cloud-init finished`, the VM screen shows that SSH is ready. On your Mac, on the same Wi-Fi:

   ```sh
   ssh -p 2222 <user>@<phone-ip>
   ```

   The exact command, with the phone's IP, is on the VM screen with a **Copy** button.

The first boot without JIT takes several minutes, later boots are much faster. The disk is a 16 GB qcow2 overlay on top of the cloud image, and cloud-init grows the root partition to fill it.

Prefer the classic installer? Create a VM from the **Ubuntu Server from ISO** template, attach the Ubuntu Server ARM64 ISO and install from the console.

<br clear="right">

## Other guides

| Guide | What it covers |
|---|---|
| [`docs/JIT-iPhone-Duo.md`](docs/JIT-iPhone-Duo.md) | Enabling JIT with StikDebug, pairing and LocalDevVPN, TXM devices on iOS 26 and 27 |
| [`docs/Windows98.md`](docs/Windows98.md) | Installing Windows 98 SE: profile, partitioning, drivers, mouse and sound |
| [`docs/WindowsXP.md`](docs/WindowsXP.md) | Installing Windows 2000 and XP |
| [`docs/Audio.md`](docs/Audio.md) | Sound cards per profile and how audio reaches the speaker |
| [`vm/README.md`](vm/README.md) | Prepared ARM64 test images (Ubuntu cloud image, Alpine) and validated QEMU command lines |

## How it works

```mermaid
flowchart LR
    subgraph iPhone["iPhone / iPad (VirtualPC.app)"]
        UI["SwiftUI<br/>list · editor · display · console"] --> Engine["VMEngineManager"]
        Engine --> Runner["QEMURunner<br/>dlopen libqemu-&lt;arch&gt;-softmmu"]
        Engine <--> QMP["QMP client<br/>pause · snapshots · save state"]
        JIT["JITManager<br/>StikDebug · TXM"] -. enables .-> Runner
        Runner --> Disk[("qcow2 disk<br/>+ ISO")]
        Runner --> VNC["VNC on a Unix socket"] --> Display["VNC client<br/>display · keyboard · mouse"]
        Runner --> Audio["coreaudio-ios<br/>RemoteIO speaker"]
        Runner --> Net["libslirp NAT<br/>hostfwd 2222 → 22"]
        Transfer["Transfer<br/>OVA · VDI · VMDK · .vpcvm"] --> Disk
    end
    Mac["💻 Mac on the same Wi-Fi"] -- "ssh -p 2222 user@phone-ip" --> Net
```

- **App (`app/`)**: SwiftUI, generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen). QEMU is not linked at build time. The app loads `libqemu-<arch>-softmmu.dylib` with `dlopen` and calls `qemu_init` and `qemu_main_loop` on its own thread.
- **Engine (`qemu/`)**: QEMU for iOS arm64, built with UTM's dependency scripts plus VirtualPC's patches: a JIT memory region hand-off for StikDebug (`qemu_ios_set_jit_region`, `split-wx=on`), a native iOS audio driver, and a cross-build fix. Each architecture ships as a JIT and a TCI variant.
- **JIT**: on current iOS, JIT is only available while a debugger is attached. StikDebug attaches, the app maps a RX/RW region pair and hands it to QEMU before `qemu_init`. Without it QEMU runs in TCI.

## Building from source

### Requirements

| | |
|---|---|
| Mac | Apple silicon recommended. Xcode 16 or later, Homebrew |
| Tools | `brew install xcodegen` for the app. For QEMU also `meson ninja pkg-config bison flex gettext nasm cmake glib` |
| Device | iPhone or iPad on iOS / iPadOS 17 or later |
| Signing | A free or paid Apple developer account. The entitlements `increased-memory-limit` and `extended-virtual-addressing` need a paid account |

### 1. Build QEMU for iOS

```sh
git clone https://github.com/vahidzekic/VirtualPC.git
cd VirtualPC
qemu/scripts/build-qemu-ios.sh ios       # TCG + JIT build
qemu/scripts/build-qemu-ios.sh ios-tci   # TCI interpreter build (App Store)

# Collect libqemu-{aarch64,i386,x86_64}-softmmu + dependencies + share/qemu into a dist folder
qemu/scripts/package-qemu-dist.sh <UTM sysroot> <dist>/ios-arm64
qemu/scripts/package-qemu-dist.sh <UTM tci sysroot> <dist>/ios-tci-arm64
```

The script clones UTM, adds VirtualPC's patches from `qemu/patches/` and enables the `coreaudio` audiodev. A full build takes a while. Built libraries are not committed.

### 2. Embed QEMU into the app

```sh
cd app
# Debug / sideload: JIT and TCI variants
Scripts/embed-qemu.sh <dist>/ios-tci-arm64 <dist>/ios-arm64
# Release / App Store: TCI only
QEMU_OUT="$PWD/QEMU-TCI" Scripts/embed-qemu.sh <dist>/ios-tci-arm64
```

This fills `app/QEMU/` (or `app/QEMU-TCI/`, both gitignored) with the dylibs rewritten to `@rpath`, the QEMU data folder (BIOS, VGA BIOS, keymaps) and the ARM64 UEFI firmware. The **Embed QEMU** build phase copies and signs them into the `.app`.

### 3. Build the app

```sh
xcodegen generate
open VirtualPC.xcodeproj
```

Set your team under **Signing & Capabilities** (or change `DEVELOPMENT_TEAM` and the bundle ID prefix in `app/project.yml`), pick your device and press **Run**.

- **Debug** is the sideload build: JIT plus TCI, StikDebug bridge, background mode.
- **Release** is the App Store build: `NO_JIT`, TCI only from `app/QEMU-TCI`, the App Store Info.plist phase strips the StikDebug scheme and background audio.

Without an embedded QEMU the app still builds and runs in the Simulator with a simulated engine, which is handy for UI work.

## Tests

| Suite | Where | What |
|---|---|---|
| Transfer tests | [`app/TransferTests/`](app/TransferTests) · [CI](.github/workflows/transfer-tests.yml) | Builds the import/export code as a CLI tool and round-trips fixtures made with `qemu-img` and real VirtualBox (`VBoxManage`). Runs on GitHub Actions. |
| Template tests | [`app/TemplateTests/`](app/TemplateTests) | Checks the on-device ISO 9660 writer and cloud-init seed against a Python reference. |
| UI tests | [`app/UITests/`](app/UITests) | Demo flows, Ubuntu quick setup, SSH and the VNC display (with a test VNC socket) in the Simulator. |

## Project layout

```
.
├── app/                     SwiftUI app (XcodeGen: project.yml, project-ui.yml)
│   ├── VirtualPC/
│   │   ├── App/             app entry point, UI demo mode
│   │   ├── Display/         VNC client, display view, keys, audio over VNC
│   │   ├── Engine/          VM engine, QEMU runner and arguments, QMP, native audio
│   │   ├── JIT/             StikDebug bridge, JIT region setup
│   │   ├── Models/          VM configuration, hardware profiles
│   │   ├── Storage/         VM store, qcow2 disks, snapshots
│   │   ├── Templates/       Ubuntu cloud template, cloud-init, ISO 9660 writer
│   │   ├── Transfer/        import/export: OVA, OVF, VDI, VMDK, qcow2, .vpcvm
│   │   └── Views/           SwiftUI screens and adaptive layout
│   ├── Scripts/             embed-qemu.sh, App Store Info.plist, test VM helpers
│   ├── TransferTests/       import/export tests
│   ├── TemplateTests/       ISO / cloud-init tests
│   └── UITests/             simulator UI tests
├── qemu/                    QEMU for iOS: build scripts and patches
├── vm/                      prepared ARM64 test images and command lines
├── docs/                    guides, App Store metadata, privacy and support pages
└── assets/                  logo, icons, banners and README images
```

## Roadmap

- [x] SwiftUI VM manager with adaptive split layout for foldables and iPad
- [x] QEMU for iOS linked at runtime, ARM64 and x86 guests
- [x] JIT through StikDebug on iOS 27 (TXM), TCI fallback
- [x] Ubuntu Server in a few taps (cloud image + cloud-init seed made on the phone)
- [x] Port forwarding and SSH command helper
- [x] Graphical display (built-in VNC client) with keyboard and mouse
- [x] Native iOS audio backend for QEMU
- [x] Pause, saved state and qcow2 snapshots
- [x] Import and export, including VirtualBox OVA and snapshot chains
- [x] App Store build without JIT (TCI)
- [ ] App Store release 1.0.0
- [ ] English and Serbian localization
- [ ] Shared folders between the Mac and the guest
- [ ] Microphone input for guests
- [ ] USB and gamepad passthrough

## FAQ

<details>
<summary><b>Why is it slow without JIT?</b></summary>

iOS does not let App Store apps generate executable code, so QEMU's TCI interpreter executes guest instructions one by one instead of translating them to native ARM code. ARM64 Linux servers are fine, graphical x86 desktops really want the sideload build with JIT.
</details>

<details>
<summary><b>Does it use Apple's Hypervisor framework?</b></summary>

No. Hypervisor.framework is not available to iOS apps, so VirtualPC emulates the machine with QEMU.
</details>

<details>
<summary><b>Can I run Windows?</b></summary>

Yes, classic 32-bit Windows (95, 98, ME, 2000, XP) with the matching hardware profile, using your own installer and license. With JIT, Windows 98 is comfortable to use. Modern Windows is too heavy for emulation on a phone.
</details>

<details>
<summary><b>Does a VM keep running when I leave the app?</b></summary>

In the sideload build you can turn on background running per VM. The App Store build pauses with the app, as iOS requires.
</details>

<details>
<summary><b>Where are my machines stored?</b></summary>

In the app's Documents folder, visible in Files → On My iPhone → VirtualPC. Exports go to the `Exports` subfolder.
</details>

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

## Contributing

Issues and pull requests are welcome. Please keep changes focused, describe how you tested them (device, iOS version, guest), and run the transfer tests when touching `app/VirtualPC/Transfer/`. By contributing you agree that your work is licensed under the GPLv2, like the rest of the project.

## License

VirtualPC is free software, licensed under the [GNU General Public License v2](LICENSE), the same license as QEMU, which it embeds. Copyright © 2026 Vahid Zekic.

Third-party components keep their own licenses: QEMU (GPLv2), UTM build scripts (Apache 2.0), GLib, pixman, libslirp and other dependencies (LGPL, MIT, BSD). Operating systems you run inside VirtualPC are subject to their own licenses.

[Privacy Policy](https://vahidzekic.github.io/VirtualPC/privacy.html) · [Support](https://vahidzekic.github.io/VirtualPC/support.html)

## Credits

- [QEMU](https://www.qemu.org), the emulator that does the real work.
- [UTM](https://github.com/utmapp/UTM), whose iOS build scripts and research made QEMU on iOS practical.
- [StikDebug](https://github.com/StephenDev0/StikDebug), for enabling JIT on modern iOS.
- [libslirp](https://gitlab.freedesktop.org/slirp/libslirp), [GLib](https://gitlab.gnome.org/GNOME/glib) and [pixman](https://gitlab.freedesktop.org/pixman/pixman).

<p align="center">
  <img src="assets/logo/virtualpc-glyph.png" width="40" alt=""><br>
  <sub>Made by Vahid Zekic.</sub>
</p>
