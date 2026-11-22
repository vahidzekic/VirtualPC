#!/bin/bash
# Xcode build faza: kopira app/QEMU (napravljen sa Scripts/embed-qemu.sh) u .app i potpisuje dylib-ove.
# Ako QEMU/ ne postoji, app se gradi bez pravog QEMU-a (simulirani engine).
set -euo pipefail
SRC="$SRCROOT/QEMU"
[[ -d "$SRC/Frameworks" ]] || { echo "note: QEMU/ ne postoji, preskačem (simulirani engine)"; exit 0; }

APP="$TARGET_BUILD_DIR/$WRAPPER_NAME"
FW="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
mkdir -p "$FW"
rsync -a "$SRC/Frameworks/" "$FW/"
[[ -d "$SRC/qemu" ]] && rsync -a --delete "$SRC/qemu/" "$APP/qemu/"
[[ -f "$SRC/edk2-aarch64-code.fd" ]] && cp "$SRC/edk2-aarch64-code.fd" "$APP/"

if [[ "${CODE_SIGNING_ALLOWED:-YES}" == "YES" && -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]]; then
  for f in "$FW"/*.dylib "$FW"/*.framework; do
    [[ -e "$f" ]] || continue
    codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" --timestamp=none "$f"
  done
fi
