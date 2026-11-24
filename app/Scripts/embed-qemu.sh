#!/bin/bash
# (kompatibilno sa macOS /bin/bash 3.2)
# Pripremi QEMU za ugradnju u VirtualPC.app (pokreće se na Mac-u).
#
#   Scripts/embed-qemu.sh <dist> [<dist> ...]
#   npr. Scripts/embed-qemu.sh ~/VirtualPC-qemu/qemu/dist/ios-tci-arm64 ~/VirtualPC-qemu/qemu/dist/ios-arm64
#   TestFlight (Release, bez JIT-a): QEMU_OUT="$PWD/QEMU-TCI" Scripts/embed-qemu.sh ~/VirtualPC-qemu/qemu/dist/ios-tci-arm64
#
# Svaki <dist> ima lib/ (libqemu-*-softmmu.dylib + zavisnosti) i share/qemu. Varijanta se prepoznaje sama:
#   <dist>/VARIANT = JIT|TCI, inače "tci" u imenu foldera -> TCI, inače simbol qemu_ios_set_jit_region -> JIT
#   JIT -> Frameworks/libqemu-<arch>-softmmu.dylib,  TCI -> Frameworks/libqemu-<arch>-softmmu-tci.dylib
# Zavisnosti su iste za obe varijante i dele se. Rezultat ide u app/QEMU/ (gitignored):
#   QEMU/Frameworks/*.dylib   install name -> @rpath
#   QEMU/qemu/                share/qemu (BIOS-i, keymaps) -> -L <bundle>/qemu
#   QEMU/edk2-aarch64-code.fd UEFI za ARM64 VM-ove
# Zavisnosti kojih nema u <dist>/lib traže se u EXTRA_LIB_DIRS (dvotačkom odvojeni folderi).
# Build faza "Embed QEMU" (project.yml) ih kopira u .app i potpisuje.
set -euo pipefail
[[ $# -ge 1 ]] || { echo "upotreba: $0 <dist> [<dist> ...]" >&2; exit 1; }
APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${QEMU_OUT:-$APP_DIR/QEMU}"   # TestFlight: QEMU_OUT=app/QEMU-TCI, samo TCI dist
rm -rf "$OUT"; mkdir -p "$OUT/Frameworks"
seen=" "

copy_with_deps() {   # $1 = putanja, $2 = ime u Frameworks/, $3 = lib/ folder
  local f="$1" name="$2" lib="$3" dep depname fw
  case "$seen" in *" $name "*) return ;; esac
  seen="$seen$name "
  cp -L "$f" "$OUT/Frameworks/$name"
  chmod u+w "$OUT/Frameworks/$name"
  for dep in $(otool -L "$f" | tail -n +2 | awk '{print $1}'); do
    depname="$(basename "$dep")"
    case "$dep" in /usr/lib/*|/System/*) continue ;; esac
    [[ "$depname" == libqemu-* ]] && continue
    case "$dep" in
      @rpath/*.framework/*)   # npr. @rpath/Hypervisor.framework/Hypervisor (UTM-ov HVF stub u JIT build-u)
        fw="${dep#@rpath/}"; fw="${fw%%/*}"
        case "$seen" in *" $fw "*) continue ;; esac
        seen="$seen$fw "
        if [[ -d "$lib/$fw" ]]; then cp -R "$lib/$fw" "$OUT/Frameworks/$fw"; chmod -R u+w "$OUT/Frameworks/$fw"; fi
        continue ;;
    esac
    if [[ -e "$lib/$depname" ]]; then
      copy_with_deps "$lib/$depname" "$depname" "$lib"
    else
      # Zavisnost koje nema u dist/lib (npr. libvulkan.1.dylib za libvirglrenderer): traži u EXTRA_LIB_DIRS.
      local d
      for d in $(echo "${EXTRA_LIB_DIRS:-}" | tr ':' ' '); do
        if [[ -e "$d/$depname" ]]; then copy_with_deps "$d/$depname" "$depname" "$d"; break; fi
      done
    fi
  done
  return 0
}

for DIST in "$@"; do
  LIB="$DIST/lib"
  ls "$LIB"/libqemu-*-softmmu.dylib >/dev/null 2>&1 || { echo "Nema libqemu-*-softmmu.dylib u $LIB" >&2; exit 1; }
  # Varijanta: <dist>/VARIANT (JIT|TCI), pa "tci" u imenu dist foldera, pa simbol.
  # Simbol sam više nije dovoljan: od 2d00aa0 ga izvozi i TCI build (no-op).
  if [[ -f "$DIST/VARIANT" ]]; then
    variant="$(tr -d '[:space:]' < "$DIST/VARIANT" | tr '[:lower:]' '[:upper:]')"
  elif [[ "$(basename "$DIST")" == *tci* ]]; then
    variant=TCI
  elif nm -gU "$(ls "$LIB"/libqemu-*-softmmu.dylib | head -1)" 2>/dev/null | grep -q '_qemu_ios_set_jit_region$'; then
    variant=JIT
  else
    variant=TCI
  fi
  [[ "$variant" == JIT || "$variant" == TCI ]] || { echo "Nepoznat VARIANT u $DIST: $variant" >&2; exit 1; }
  for q in "$LIB"/libqemu-*-softmmu.dylib; do
    base="$(basename "$q" .dylib)"
    if [[ "$variant" == JIT ]]; then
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

# Provera: svaka @rpath zavisnost mora biti u Frameworks/, inače dlopen pada ("Greška: kod -3").
missing=""
for f in "$OUT"/Frameworks/*.dylib; do
  for dep in $(otool -L "$f" | tail -n +2 | awk '{print $1}' | grep '^@rpath/' || true); do
    [[ -e "$OUT/Frameworks/${dep#@rpath/}" ]] || missing="$missing ${dep#@rpath/}($(basename "$f"))"
  done
done
if [[ -n "$missing" ]]; then
  echo "GREŠKA: nedostaju zavisnosti:$missing" >&2
  echo "Dodaj folder sa njima: EXTRA_LIB_DIRS=~/VirtualPC-qemu/qemu/UTM/sysroot-iOS-TCI-arm64/lib $0 $*" >&2
  exit 1
fi

# Framework u .app mora imati Info.plist, inače instalacija na telefon odbije aplikaciju.
for fwdir in "$OUT"/Frameworks/*.framework; do
  [[ -d "$fwdir" ]] || continue
  fwname="$(basename "$fwdir" .framework)"
  if [[ ! -f "$fwdir/Info.plist" ]]; then
    cat > "$fwdir/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>$fwname</string>
  <key>CFBundleIdentifier</key><string>com.vahidzekic.virtualpc.$fwname</string>
  <key>CFBundleName</key><string>$fwname</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>MinimumOSVersion</key><string>17.0</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
</dict></plist>
PLIST
  fi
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
