# Windows XP na VirtualPC

## Šta treba

- **JIT uključen** preko StikDebug-a (vidi `JIT-iPhone-Duo.md`). Bez JIT-a QEMU radi kao TCI interpreter i XP je preko 10 puta sporiji: instalacija tada traje veći deo dana, a rad je jedva upotrebljiv. Sa JIT-om očekuj instalaciju od oko 1 do 2 sata i rad nalik starom računaru od 300 do 500 MHz.
- Sopstveni Windows XP (32-bit, najbolje SP3) instalacioni ISO i ključ. Aplikacija ne preuzima Windows.
- QEMU sa `libqemu-i386-softmmu.dylib` i `qemu/` data folderom u aplikaciji (već je u main grani).

## Koraci

1. `+` → **Šablon: Windows XP** → izaberi ISO → **Napravi**.
2. Pokreni VM i pritisni bilo koji taster kad piše "Press any key to boot from CD".
3. Plavi deo instalacije: Enter, F8 (prihvati licencu), zatim napravi particiju preko celog diska i formatiraj je kao NTFS (brzo formatiranje).
4. Posle prvog restarta instalacija nastavlja sa diska; CD ostaje ubačen. Ne pritiskaj taster kad opet ponudi boot sa CD-a.
5. Kad je XP instaliran, zaustavi VM i isključi **Pokreni sa CD-a**.

## Virtuelni hardver ("Windows 2000/XP")

| Uređaj | QEMU | Zašto |
|---|---|---|
| Ploča | `-M pc` (i440FX + PIIX3, ACPI) | XP ga zna bez drajvera |
| CPU | `-cpu pentium3`, 1 jezgro | instalacija bira HAL po broju CPU-a; jedno je najsigurnije |
| RAM | 512 MB | dovoljno za XP i nekoliko programa |
| Disk / CD | IDE, qcow2 10 GB | XP nema AHCI/virtio drajvere bez F6 diskete |
| Grafika | `-vga cirrus` | XP ima Cirrus drajver (do 1024×768); `std` bi ostao na 640×480 sa 16 boja |
| Mreža | `rtl8139` + user net | Realtek RTL8139 drajver je u XP-u |
| Zvuk | `AC97` | XP ima drajver za Intel 82801AA AC'97 |
| Miš | `-usb -device usb-tablet` | kad XP učita USB, kursor ide tačno gde je prst |
| Sat | `-rtc base=localtime` | Windows čuva lokalno vreme |

## Miš i tastatura

- Tokom plavog dela instalacije radi PS/2 miš, pa prst radi kao touchpad (kao u Win98).
- Kad XP učita USB drajvere, QEMU prelazi na tablet i aplikacija to sama prepozna: tap klikne tačno na to mesto, prevlačenje pomera kursor ispod prsta, tap sa dva prsta je desni klik.
- Traka iznad ekrana ima Ctrl+Alt+Del (za prijavu), Start, Esc, Alt+F4, F1–F12 i strelice.

## Zvuk

Isto kao kod Win98 (vidi [Audio.md](Audio.md)): nativni `coreaudio` audiodev, a sa starijim QEMU build-om zvuk ide kroz VNC.

## Saveti

- Posle instalacije isključi vizuelne efekte (System Properties → Advanced → Performance → "Adjust for best performance") i pozadinu; to dosta ubrzava rad.
- Za mrežu sa Mac-a možeš dodati port 3389 (Remote Desktop, samo XP Professional).
- Jedan VM u isto vreme.
