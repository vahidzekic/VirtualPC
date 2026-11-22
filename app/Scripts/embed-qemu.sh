#!/bin/bash
# (kompatibilno sa macOS /bin/bash 3.2)
# Pripremi QEMU za ugradnju u VirtualPC.app (pokreće se na Mac-u).
#
#   Scripts/embed-qemu.sh <dist> [<dist> ...]
#   npr. Scripts/embed-qemu.sh ~/VirtualPC-qemu/qemu/dist/ios-tci-arm64 ~/VirtualPC-qemu/qemu/dist/ios-arm64
#
# Svaki <dist> ima lib/ (libqemu-*-softmmu.dylib + zavisnosti) i share/qemu. Varijanta se prepoznaje sama:
#   ima simbol qemu_ios_set_jit_region -> JIT  -> Frameworks/libqemu-<arch>-softmmu.dylib
#   nema ga                            -> TCI  -> Frameworks/libqemu-<arch>-softmmu-tci.dylib
# Zavisnosti su iste za obe varijante i dele se. Rezultat ide u app/QEMU/ (gitignored):
#   QEMU/Frameworks/*.dylib   install name -> @rpath
#   QEMU/qemu/                share/qemu (BIOS-i, keymaps) -> -L <bundle>/qemu
#   QEMU/edk2-aarch64-code.fd UEFI za ARM64 VM-ove
# Build faza "Embed QEMU" (project.yml) ih kopira u .app i potpisuje.
set -euo pipefail
[[ $# -ge 1 ]] || { echo "upotreba: $0 <dist> [<dist> ...]" >&2; exit 1; }
APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$APP_DIR/QEMU"
rm -rf "$OUT"; mkdir -p "$OUT/Frameworks"
seen=" "

copy_with_deps() {   # $1 = putanja, $2 = ime u Frameworks/, $3 = lib/ folder
  local f="$1" name="$2" lib="$3" dep depname
  case "$seen" in *" $name "*) return ;; esac
  seen="$seen$name "
  cp -L "$f" "$OUT/Frameworks/$name"
  chmod u+w "$OUT/Frameworks/$name"
  for dep in $(otool -L "$f" | tail -n +2 | awk '{print $1}'); do
    depname="$(basename "$dep")"
    case "$dep" in /usr/lib/*|/System/*) continue ;; esac
    [[ "$depname" == libqemu-* ]] && continue
    [[ -e "$lib/$depname" ]] && copy_with_deps "$lib/$depname" "$depname" "$lib"
  done
  return 0
}

for DIST in "$@"; do
  LIB="$DIST/lib"
  ls "$LIB"/libqemu-*-softmmu.dylib >/dev/null 2>&1 || { echo "Nema libqemu-*-softmmu.dylib u $LIB" >&2; exit 1; }
  for q in "$LIB"/libqemu-*-softmmu.dylib; do
    base="$(basename "$q" .dylib)"
    if nm -gU "$q" 2>/dev/null | grep -q '_qemu_ios_set_jit_region$'; then
      name="$base.dylib"; kind=JIT
    else
      name="$base-tci.dylib"; kind=TCI
    fi
    echo "  $kind  $(basename "$q") -> $name"
    copy_with_deps "$q" "$name" "$LIB"
  done
  if [[ -d "$DIST/share/qemu" && ! -d "$OUT/qemu" ]]; then
    cp -R "$DIST/share/qemu" "$OUT/qemu"
  fi
done

# Install name-ovi -> @rpath/<ime u Frameworks/>, i reference na zavisnosti -> @rpath.
for f in "$OUT"/Frameworks/*.dylib; do
  install_name_tool -id "@rpath/$(basename "$f")" "$f" 2>/dev/null
  for dep in $(otool -L "$f" | tail -n +2 | awk '{print $1}'); do
    depname="$(basename "$dep")"
    if [[ -e "$OUT/Frameworks/$depname" && "$dep" != "@rpath/$depname" ]]; then
      install_name_tool -change "$dep" "@rpath/$depname" "$f" 2>/dev/null
    fi
  done
done

# ARM64 UEFI firmware u koren bundle-a.
fw="$(ls "$OUT"/qemu/edk2-aarch64-code.fd "$OUT"/qemu/edk2-aarch64-code.fd.bz2 2>/dev/null | head -1 || true)"
case "$fw" in
  *.bz2) bunzip2 -c "$fw" > "$OUT/edk2-aarch64-code.fd" ;;
  "") echo "UPOZORENJE: nema edk2-aarch64-code.fd, ARM64 VM-ovi neće bootovati" >&2 ;;
  *) cp "$fw" "$OUT/edk2-aarch64-code.fd" ;;
esac

echo "Spremno u $OUT:"
ls -1 "$OUT/Frameworks" | sed 's/^/  /'
du -sh "$OUT" | sed 's/^/  ukupno: /'
