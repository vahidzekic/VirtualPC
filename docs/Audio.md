# Zvuk u VM-ovima

## Zvučne kartice po profilu

| Profil | Kartica | Za koga |
|---|---|---|
| Klasični PC (Win9x/DOS) | `sb16` (IRQ 5, DMA 1/5) | Win95/98/ME i DOS igre je nađu bez drajvera |
| Windows 2000/XP | `AC97` (Intel 82801AA) | XP ima ugrađen drajver |
| Moderan x86 sa grafičkim ekranom | `ich9-intel-hda` + `hda-output` | Linux desktop, Windows Vista i noviji |
| ARM64 / serijska konzola | nema | |

## Kako zvuk stiže do telefona

**Nativno (podrazumevano od ovog build-a).** UTM pravi iOS QEMU sa `--disable-coreaudio`, a macOS `coreaudio` drajver ionako koristi AudioObject HAL koji na iOS-u ne postoji. `qemu/patches/qemu-ios-coreaudio.patch` dodaje `audio/coreaudio-ios.m`: isti audiodev `coreaudio`, ali svira preko AudioUnit RemoteIO (float32, frekvencija koju bira gost, 4 bafera po ~11,6 ms). `qemu/scripts/build-qemu-ios.sh` dodaje patch i skida `--disable-coreaudio` iz UTM-ove skripte.

Patch izvozi i dve funkcije koje aplikacija nalazi preko `dlsym`:

- `qemu_ios_audio_set_muted(bool)`: dugme za zvuk na ekranu VM-a. Gost svira normalnom brzinom, samo se ne čuje.
- `qemu_ios_audio_resume()`: iOS zaustavi RemoteIO na prekidu (poziv, Siri, alarm) i ne pokreće ga sam. `NativeAudio` ga vraća kad stigne `AVAudioSession.interruptionNotification` sa `.ended`.

Ako ih biblioteka ima (`QEMURunner.hasNativeAudio`), komanda je `-audiodev coreaudio,id=snd0`, a VNC ne dobija zvuk (da se ne bi čuo dva puta). Zvuk se tada čuje i kad ekran VM-a nije otvoren.

**Preko VNC-a (stari QEMU build).** Ako biblioteka nema te simbole, audiodev je `none`, a VNC server preuzima zvuk (`-vnc ...,audiodev=snd0`, QEMU audio proširenje) i `VNCAudioPlayer` ga pušta preko AVAudioEngine-a (S16, stereo, 44,1 kHz). Ovo radi samo dok je ekran VM-a povezan.

Audio sesija je `.playback` + `.mixWithOthers` (čuje se i kad je prekidač za nečujno uključen, a ne gasi muziku na telefonu).

## Šta još nema

- Mikrofon (snimanje u gostu): drajver ima samo izlaz (`max_voices_in = 0`).
