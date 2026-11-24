# Windows 98 na VirtualPC

## Šta treba

- JIT uključen preko StikDebug-a (vidi `JIT-iPhone-Duo.md`). Bez JIT-a x86 emulacija radi kao interpreter i Win98 je praktično neupotrebljiv.
- Sopstveni Windows 98 (SE) instalacioni ISO i ključ. Aplikacija ne preuzima Windows.
- QEMU build sa `libqemu-i386-softmmu.dylib` u `Frameworks/` i QEMU data folderom (`share/qemu`) u bundle-u kao `qemu/` (SeaBIOS `bios-256k.bin`, `vgabios-cirrus.bin`, `kvmvapic.bin`, option ROM-ovi). Aplikacija prosleđuje `-L <bundle>/qemu`.

## Koraci

1. `+` → **Šablon: Windows 98** → izaberi ISO → **Napravi**.
2. Pokreni VM. Na ekranu izaberi "Boot from CD-ROM", pa "Start Windows 98 Setup from CD-ROM".
3. Setup traži da se disk particioniše i formatira (FAT32, "large disk support": Yes).
4. Kad je instalacija gotova, zaustavi VM i isključi **Pokreni sa CD-a**.

## Virtuelni hardver ("Klasični PC")

| Uređaj | QEMU | Zašto |
|---|---|---|
| Ploča | `-M pc` (i440FX + PIIX3) | Win98 ga zna bez drajvera |
| CPU | `-cpu pentium2`, `-smp 1` | Win9x koristi jedno jezgro |
| RAM | 256 MB | Win98 ume da padne sa > 512 MB |
| Disk / CD | IDE (`if=ide`), qcow2 | Win98 nema virtio drajvere |
| Grafika | `-vga cirrus` | Win98 ima Cirrus Logic 5446 drajver (do 1024×768, 16-bit) |
| Mreža | `ne2k_pci` + user net | NE2000 drajver je u Win98 |
| Zvuk | `sb16` (IRQ 5, DMA 1/5) | Win98 ga sam pronađe |
| Sat | `-rtc base=localtime` | Windows čuva lokalno vreme |

## Ekran, miš i tastatura

QEMU daje sliku preko VNC-a na unix socketu (`-vnc unix:<tmp>/<id>-v.sock`), a aplikacija ima svoj mali VNC klijent (`VirtualPC/Display/`).

- Prst radi kao touchpad (Win98 ima PS/2 miš, koji je relativan): prevuci = pomeri kursor, tap = levi klik, dva prsta tap = desni klik, zadrži pa prevuci = prevlačenje, dva prsta gore/dole = točkić.
- Traka iznad ekrana: tastatura, Esc, Start, Ctrl+Alt+Del, Alt+F4, Tab, strelice, F1–F12, desni klik, zvuk, ceo ekran.
- Hardverska tastatura radi kad je tastatura uključena dugmetom (pogled tada prima tastere).

## Zvuk

Vidi [Audio.md](Audio.md). Ukratko: naš iOS build QEMU-a ima audiodev `coreaudio` koji svira preko RemoteIO (`qemu/patches/qemu-ios-coreaudio.patch`), pa je komanda `-audiodev coreaudio,id=snd0 -device sb16,audiodev=snd0`. Sa starijim QEMU build-om bez njega audiodev je `none`, a zvuk ide kroz VNC (`-vnc ...,audiodev=snd0`) do AVAudioEngine-a u aplikaciji.

## Ograničenja

- Jedan VM u isto vreme (QEMU ima globalno stanje).
- Brzina zavisi od JIT-a; očekuj približno Pentium 200–300 MHz klasu.
