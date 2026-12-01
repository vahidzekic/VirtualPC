# App Store metadata (en-US)

Copy these fields into App Store Connect → VirtualPC (app id 6838300923) → version 1.0.0.

| Field | Value | Limit |
|---|---|---|
| Name | VirtualPC | 30 |
| Subtitle | Virtual machines on iPhone | 30 |
| Promotional text | Run Linux, DOS and classic Windows in a real virtual machine. Set up Ubuntu Server in a few taps and SSH in from your Mac. | 170 |
| Keywords | virtual machine,vm,qemu,emulator,linux,ubuntu,ssh,server,x86,arm64,dos,virtualbox,retro,pc | 100 |
| Primary category | Developer Tools |
| Secondary category | Utilities |
| Support URL | https://vahidzekic.github.io/VirtualPC/support.html |
| Marketing URL | https://github.com/vahidzekic/VirtualPC |
| Privacy Policy URL | https://vahidzekic.github.io/VirtualPC/privacy.html |
| Copyright | 2026 Vahid Zekic |
| Price | Free (recommended: GPL app, source is public anyway) |

## Description (max 4000)

VirtualPC runs full virtual machines on your iPhone and iPad, powered by the open source QEMU emulator.

Create a machine, attach your own installer ISO or disk image, and boot it. VirtualPC emulates a complete computer: processor, memory, disk, network, display and sound.

UBUNTU SERVER IN A FEW TAPS
Pick the Ubuntu template and VirtualPC downloads the official Ubuntu cloud image from Canonical, verifies its checksum, creates your user and opens SSH. Connect from your Mac with the command the app shows you.

BRING YOUR OWN SYSTEM
• ARM64 and x86 machines (32-bit and 64-bit)
• Ready-made hardware profiles for Linux, Windows 98 and Windows 2000/XP era PCs (you provide the installer and license)
• qcow2 disks with snapshots, pause and saved state
• Import from VirtualBox (OVA, OVF, VBOX, VDI, VMDK) and export to share a machine through Files or AirDrop

SCREEN, KEYBOARD AND SOUND
• Live display with touch or trackpad mouse, pinch to zoom and full screen
• Hardware keyboard support plus sticky Ctrl, Alt and Shift keys
• Guest sound through the iPhone speaker
• Serial console for headless servers

NETWORKING
• Built-in NAT networking for the guest
• Port forwarding, for example phone port 2222 to guest port 22, so you can SSH into the VM from another computer on the same Wi-Fi

DESIGNED FOR BIG SCREENS
One column on a phone, list and machine side by side on iPad and on unfolded foldable iPhones.

PRIVATE BY DESIGN
No accounts, no analytics, no ads. Your machines stay on your device.

Notes
• VirtualPC does not include any operating system. You supply the software you run and are responsible for having the right to use it.
• The App Store version runs QEMU in interpreter mode (no JIT), so emulation is slower than on a desktop. Lightweight Linux servers and older systems work best.
• VirtualPC is free software. QEMU is licensed under the GNU GPL v2; the complete source code is available at github.com/vahidzekic/VirtualPC.

## What's New (1.0.0)

First release.

## App Review Information

- Sign-in required: No
- Contact: Vahid Zekic (phone/e-mail entered by Vahid in App Store Connect)
- Notes: see review-notes.md (paste the "Notes for the reviewer" section)

## Age rating questionnaire (2025+ system)

All content questions: None. Capabilities:
- Unrestricted Web Access: **Yes** (a guest OS can run its own browser through the VM's network). This makes the rating 18+; UTM SE answered the same way. If Vahid prefers a lower rating, answer No only after confirming with Apple, because a wrong answer is a common rejection reason.
- User-generated content / messaging / gambling / contests: No
- Parental controls / age assurance: No

## App Privacy ("nutrition label")

- Data collection: **No, we do not collect data from this app.**
  - No analytics SDKs, no accounts, no tracking. Downloads from cloud-images.ubuntu.com are ordinary HTTPS GETs started by the user; nothing about the user is sent.
- Tracking: No.

## Export compliance

The build sets `ITSAppUsesNonExemptEncryption = NO` and App Store Connect will not ask again. Justification:
QEMU is linked with standard crypto libraries (GnuTLS/Nettle via the UTM build) used only for standard functions (TLS for VNC/HTTPS, disk image encryption formats). This is mass-market software using only standard algorithms and it is publicly available open source, which is exempt from US export documentation (EAR 734.3(b)(3) and 740.17(b)(1)). France: if Apple asks for the French encryption declaration, answer that the app is available in France and uses only standard encryption; otherwise no document is needed.
If unsure, the safe alternative is to set the key to YES and answer in App Store Connect "uses standard encryption algorithms" → "available in France: yes" → no documentation required for open source.

## Screenshots

Required sets (App Store Connect only needs the largest size per device family):
- iPhone 6.9" — 1320 × 2868 (portrait) — 3 to 10 images
- iPad 13" — 2064 × 2752 (portrait) — 3 to 10 images (app supports iPad, so this is required)

Planned shots (captured in the simulator with the Debug `-uiDemo` data, no fake UI):
1. Machine list with Ubuntu, Windows 98 and Alpine — "Real virtual machines on your iPhone"
2. Ubuntu in a few taps screen — "Ubuntu Server in a few taps"
3. Running VM with SSH command — "SSH in from your Mac"
4. VM display (VNC) full screen — "Screen, keyboard and mouse"
5. Import from VirtualBox — "Import from VirtualBox"
6. iPad split view — "Built for big screens"
