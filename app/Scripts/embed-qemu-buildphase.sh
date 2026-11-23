#!/bin/bash
# Xcode build faza: kopira QEMU (napravljen sa Scripts/embed-qemu.sh) u .app i potpisuje ga.
# Izvor je $SRCROOT/$QEMU_EMBED_DIR (Debug: QEMU = JIT + TCI, Release/TestFlight: QEMU-TCI = samo TCI).
# Ako folder ne postoji, app se gradi bez pravog QEMU-a (simulirani engine).
#
# Svaki dylib se pakuje kao framework (Frameworks/<ime>.framework/<ime>): App Store/TestFlight
# odbija "gole" .dylib fajlove u Frameworks/. Install name-ovi i reference se prepisuju na
# @rpath/<ime>.framework/<ime>; QEMURunner traži libqemu-<arch>-softmmu[-tci].framework.
set -euo pipefail
SRC="$SRCROOT/${QEMU_EMBED_DIR:-QEMU}"
[[ -d "$SRC/Frameworks" ]] || { echo "note: $SRC ne postoji, preskačem (simulirani engine)"; exit 0; }

APP="$TARGET_BUILD_DIR/$WRAPPER_NAME"
FW="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
MINOS="${IPHONEOS_DEPLOYMENT_TARGET:-17.0}"
mkdir -p "$FW"
rm -f "$FW"/libqemu-*.dylib "$FW"/lib*.dylib   # stari raspored (goli dylib-ovi)

# Gotovi .framework-ovi (npr. Hypervisor stub u JIT build-u) idu kakvi jesu.
for f in "$SRC"/Frameworks/*.framework; do
  [[ -d "$f" ]] || continue
  rsync -a --delete "$f/" "$FW/$(basename "$f")/"
done

names=""
for f in "$SRC"/Frameworks/*.dylib; do
  [[ -e "$f" ]] || continue
  n="$(basename "$f" .dylib)"
  names="$names $n"
  d="$FW/$n.framework"
  mkdir -p "$d"
  cp -f "$f" "$d/$n"
  chmod u+w "$d/$n"
  # CFBundleIdentifier sme da ima samo slova, cifre, '-' i '.'
  bid="com.vahidzekic.virtualpc.fw.$(echo "$n" | tr -c 'A-Za-z0-9.\n-' '-')"
  cat > "$d/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>$n</string>
  <key>CFBundleIdentifier</key><string>$bid</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>$n</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>MinimumOSVersion</key><string>$MINOS</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
</dict></plist>
PLIST
done

# Install name -> @rpath/<n>.framework/<n>, reference @rpath/<dep>.dylib -> @rpath/<dep>.framework/<dep>.
for n in $names; do
  bin="$FW/$n.framework/$n"
  args=(-id "@rpath/$n.framework/$n")
  for dep in $(otool -L "$bin" | tail -n +2 | awk '{print $1}' | grep '^@rpath/.*\.dylib$' || true); do
    dn="$(basename "$dep" .dylib)"
    [[ -e "$FW/$dn.framework/$dn" ]] && args+=(-change "$dep" "@rpath/$dn.framework/$dn")
  done
  install_name_tool "${args[@]}" "$bin" 2>/dev/null
done

[[ -d "$SRC/qemu" ]] && rsync -a --delete "$SRC/qemu/" "$APP/qemu/"
[[ -f "$SRC/edk2-aarch64-code.fd" ]] && cp "$SRC/edk2-aarch64-code.fd" "$APP/"

if [[ "${CODE_SIGNING_ALLOWED:-YES}" == "YES" && -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]]; then
  for f in "$FW"/*.framework; do
    [[ -e "$f" ]] || continue
    codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" --timestamp=none "$f"
  done
fi
