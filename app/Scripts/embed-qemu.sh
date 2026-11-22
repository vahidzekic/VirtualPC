#!/bin/bash
# (kompatibilno sa macOS /bin/bash 3.2)
# Pripremi QEMU za ugradnju u VirtualPC.app (pokreće se na Mac-u).
#
#   Scripts/embed-qemu.sh <sysroot>
#
# <sysroot> je izlaz UTM build skripte, npr. ~/VirtualPC-qemu/UTM/sysroot-ios-tci-arm64
# (sadrži lib/ i share/qemu/). Skripta kopira u app/QEMU/ (gitignored):
#   QEMU/Frameworks/*.dylib   libqemu-*-softmmu.dylib + sve zavisnosti, install name -> @rpath
#   QEMU/qemu/                share/qemu (BIOS, SeaBIOS, vgabios, keymaps) -> -L <bundle>/qemu
#   QEMU/edk2-aarch64-code.fd UEFI firmware za ARM64 VM-ove
# Build faza "Embed QEMU" u project.yml ih zatim kopira u .app i potpisuje.
set -euo pipefail

SYSROOT="${1:?upotreba: $0 <sysroot>}"
APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$APP_DIR/QEMU"
LIB="$SYSROOT/lib"

ls "$LIB"/libqemu-*-softmmu.dylib >/dev/null 2>&1 || { echo "Nema libqemu-*-softmmu.dylib u $LIB" >&2; exit 1; }

rm -rf "$OUT"
mkdir -p "$OUT/Frameworks"

# 1) Biblioteke: libqemu-* i rekurzivno sve zavisnosti iz sysroot-a.
queue=("$LIB"/libqemu-*-softmmu.dylib)
seen=" "
while ((${#queue[@]})); do
  f="${queue[0]}"; queue=("${queue[@]:1}")
  name="$(basename "$f")"
  case "$seen" in *" $name "*) continue ;; esac
  seen="$seen$name "
  real="$(cd "$(dirname "$f")" && pwd -P)/$(basename "$(readlink "$f" || echo "$f")")"
  [[ -f "$real" ]] || real="$f"
  cp -L "$real" "$OUT/Frameworks/$name"
  while read -r dep; do
    depname="$(basename "$dep")"
    case "$dep" in
      /usr/lib/*|/System/*) ;;
      *) if [[ -e "$LIB/$depname" ]]; then queue+=("$LIB/$depname"); fi ;;
    esac
  done < <(otool -L "$real" | tail -n +2 | awk '{print $1}')
done

# 2) Install name-ovi -> @rpath, da dyld nađe biblioteke u VirtualPC.app/Frameworks.
for f in "$OUT"/Frameworks/*.dylib; do
  chmod u+w "$f"
  install_name_tool -id "@rpath/$(basename "$f")" "$f" 2>/dev/null
  while read -r dep; do
    depname="$(basename "$dep")"
    if [[ -e "$OUT/Frameworks/$depname" && "$dep" != "@rpath/$depname" ]]; then
      install_name_tool -change "$dep" "@rpath/$depname" "$f" 2>/dev/null
    fi
  done < <(otool -L "$f" | tail -n +2 | awk '{print $1}')
done

# 3) Podaci (BIOS-i) i ARM64 UEFI firmware.
if [[ -d "$SYSROOT/share/qemu" ]]; then
  cp -R "$SYSROOT/share/qemu" "$OUT/qemu"
  fw="$OUT/qemu/edk2-aarch64-code.fd"
  [[ -f "$fw" ]] || fw="$(ls "$SYSROOT"/share/qemu/edk2-aarch64-code.fd* 2>/dev/null | head -1 || true)"
  if [[ -f "$fw" ]]; then
    case "$fw" in
      *.bz2) bunzip2 -c "$fw" > "$OUT/edk2-aarch64-code.fd" ;;
      *) cp "$fw" "$OUT/edk2-aarch64-code.fd" ;;
    esac
  fi
fi

echo "Spremno u $OUT:"
ls -1 "$OUT/Frameworks" | sed 's/^/  /'
du -sh "$OUT" | sed 's/^/  ukupno: /'
