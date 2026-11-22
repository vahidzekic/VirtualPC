# JIT za VirtualPC na iPhone Duo (iOS 27.2.1)

Stanje istraživanja: 22. 11. 2026. Ništa nije menjano na uređajima.

## Ukratko

- Na iOS 27 svi podržani uređaji (sigurno i iPhone Duo) imaju **TXM**. Tu stari trik "debugger je zakačen, pa mmap(MAP_JIT) radi" više ne važi. Izvršnu memoriju može da odobri samo spoljašnji debugger, koji upiše po bajt u svaku stranicu od 16 KB.
- Jedini put koji danas radi za sideload aplikacije: **StikDebug + skripta `universal.js`**, a aplikacija mora da implementira njihov `brk #0xf00d` protokol. Tako rade UTM, Husk (QEMU/Android na iOS 27.0, test PASS), iCube, Play! i XeniOS.
- **Xcode debugger sam po sebi nije dovoljan** (nijedan izvor ne pokazuje da LLDB servisira `brk #0xf00d`; neservisiran `brk` ruši aplikaciju). Xcode nam služi samo za instalaciju sa `get-task-allow`.
- Rizik: nema potvrđenog izveštaja baš za **27.2**. Za iOS 27.0 postoji (Husk na iPhone18,1). SideStore docs kažu da na 26.6/27 JIT radi "samo sa nekoliko aplikacija", tj. onih koje su ugradile ovaj protokol. Zato prvo proveravamo lanac na samom telefonu.
- TestFlight i App Store: JIT nije moguć. To ostaje plan za kasniju verziju bez JIT-a.

## Koraci za tebe (jednom)

1. **LocalDevVPN** iz App Store-a na iPhone Duo.
2. **StikDebug** na telefon. Najlakše za tebe: kloniraj `github.com/StikDebug/StikDebug`, otvori u Xcode-u na M4, potpiši timom "Vahid Zekic" i pokreni na telefonu (Cmd+R). Alternativa: AltStore/SideStore izvor.
3. **Pairing fajl**: napravi ga na Mac-u (npr. `iloader` ili `jitterbugpair`, telefon na kablu, "Trust") i uvezi ga u StikDebug.
4. Wi-Fi i VPN uključeni, otvori StikDebug da montira Developer Disk Image, ugasi ga (force quit) i otvori ponovo. Montiranje traje do restarta telefona.
5. **Provera lanca pre našeg koda (preporučeno):** sideload `UTM.ipa` (UTM 5.0.7+ ima podršku za iPhone Duo na iOS 27.1), pa u StikDebug "Enable JIT" za UTM. Ako UTM pokrene mali Linux sa JIT-om, znamo da 27.2.1 radi i da problem, ako ga bude, je u našem kodu.

## Svaki put kad testiraš VM

1. VPN uključen (radi i Wi-Fi i Airplane Mode).
2. Otvori VirtualPC i tapni "Uključi JIT". Aplikacija otvara `stikdebug://enable-jit?bundle-id=com.vahidzekic.virtualpc.app&pid=<pid>&script-name=universal.js`.
3. Vrati se u VirtualPC kad status pokaže "JIT spreman", pa pokreni VM.
4. Posle potpunog gašenja aplikacije JIT se mora ponovo uključiti.

## Šta aplikacija mora da uradi (kod)

Referenca: `StikJIT/INTEGRATION.md` (universal protokol) i Play--CodeGen PR #34.

1. **Potpis:** Debug build iz Xcode-a već ima `get-task-allow`. Ne dodavati `dynamic-codesigning` (ne može se dobiti). U `project.yml` dodati `LSApplicationQueriesSchemes: [stikdebug]`.
2. **Dve "naked" arm64 funkcije** (C/asm fajl u projektu):
   - `JIT26PrepareRegion(addr, len)`: `x16 = 1`, `brk #0xf00d`, rezultat u `x0`. Sa `addr = NULL` debugger sam alocira RX region. To je pouzdanija grana: PR #34 kaže da sopstveni region ne dobija upise.
   - `JIT26Detach()`: `x16 = 0`, `brk #0xf00d`.
3. **Redosled:**
   1. Čekaj `CS_DEBUGGED` (postojeći `JITStatus.isAvailable`). Bez toga `brk` = SIGTRAP i pad aplikacije.
   2. **Jednom**, pre `qemu_init`, traži ceo TCG code buffer (npr. 256 MiB; Husk: 256 MiB za ~0,75 s).
   3. Proveri rezultat (neservisiran `brk` može vratiti smeće tipa `0x690000e0`). Ponovi kratko, pa prijavi grešku.
   4. Napravi RW alias istog regiona: `vm_remap` + `vm_protect(RW)`. RX ostaje za izvršavanje, RW za pisanje (W^X).
   5. Pozovi `JIT26Detach()`, tek onda "JIT spreman".
4. **QEMU (TCG):** koristiti UTM-ov QEMU fork (Husk koristi `qemu-10.0.12-utm`) sa split W^X (`tcg_splitwx_diff`). Treba izmeniti alokaciju code buffera u `tcg/region.c` (darwin `vm_remap` grana), tako da umesto `mmap` uzme već pripremljen RX region i RW alias koje aplikacija prosledi. `tcg_splitwx_diff = rw - rx`. Kod UTM forka verovatno već postoji; to proveravamo u sledećem koraku (moja pretpostavka, nije potvrđeno).
5. **Ograničenja:** region se ne može povećati posle detach-a (treba ponovna JIT sesija), pa ga dimenzionisati unapred. Jedan VM po procesu ostaje MVP pravilo.
6. **Ne ugrađivati StikJIT.xcframework u aplikaciju:** traži odobrenje autora, oni odbijaju AI-generisane forkove i koristi Security SPI. URL šema je dovoljna.

## Izvori

- StikJIT INTEGRATION.md: https://github.com/StikDebug/StikJIT/blob/main/INTEGRATION.md
- StikDebug: https://github.com/StikDebug/StikDebug
- SideStore JIT docs: https://docs.sidestore.io/docs/advanced/jit
- Husk arhitektura (QEMU + TXM na iOS 27.0): https://github.com/Leviidev/Husk/blob/main/docs/00-architecture.md
- Play--CodeGen PR #34: https://github.com/jpd002/Play--CodeGen/pull/34
- iCube #11: https://github.com/Provenance-Emu/iCube/issues/11
- UTM izdanja: https://newreleases.io/project/github/utmapp/UTM/release/v5.0.8
- iOS 26.4 i offline JIT: https://piunikaweb.com/2026/03/26/ios-26-4-may-break-jit-for-sideloaded-apps/
