#!/bin/bash
# embed_qemu.sh - copy QEMU (JIT + TCI) and its dependency frameworks from
# UTM-built sysroots into the app bundle and re-sign them.
#
# Usage (Xcode "Run Script" build phase, after "Embed Frameworks"):
#   "$SRCROOT/scripts/embed_qemu.sh" "$SRCROOT/qemu/sysroot-ios-arm64" \
#                                    "$SRCROOT/qemu/sysroot-ios-tci-arm64"
# Uses TARGET_BUILD_DIR, FRAMEWORKS_FOLDER_PATH, EXPANDED_CODE_SIGN_IDENTITY
# from Xcode. Outside Xcode set OUT_DIR and SIGN_ID yourself.
#
# Sysroots are produced by UTM's scripts/build_dependencies.sh
# (-p ios / -p ios-tci, -a arm64); fixup.sh already turned every
# lib/libX.dylib into Frameworks/X.framework/X with install name
# @rpath/X.framework/X, so only the app's rpath (@executable_path/Frameworks)
# is required.
set -euo pipefail

JIT_SYSROOT=${1:?JIT sysroot}
TCI_SYSROOT=${2:-}
ARCH_TARGET=${QEMU_TARGET:-aarch64-softmmu}
OUT_DIR=${OUT_DIR:-"${TARGET_BUILD_DIR:?}/${FRAMEWORKS_FOLDER_PATH:?}"}
SIGN_ID=${SIGN_ID:-${EXPANDED_CODE_SIGN_IDENTITY:-}}

MAIN="qemu-$ARCH_TARGET"
mkdir -p "$OUT_DIR"

# Recursively collect @rpath/<X>.framework dependencies of a binary.
# (bash 3.2 compatible: /bin/bash on macOS has no associative arrays)
QUEUE=()
SEEN=" "
collect () {
    local bin=$1 dep name
    [ -f "$bin" ] || { echo "error: $bin not found" >&2; exit 1; }
    for dep in $(otool -L "$bin" | tail -n +2 | awk '{print $1}' | grep '^@rpath/.*\.framework/' || true); do
        name=${dep#@rpath/}; name=${name%%.framework/*}
        if [[ "$SEEN" != *" $name "* ]]; then
            SEEN="$SEEN$name "
            QUEUE+=("$name")
        fi
    done
}

SEEN=" $MAIN "
collect "$JIT_SYSROOT/Frameworks/$MAIN.framework/$MAIN"
if [ -n "$TCI_SYSROOT" ]; then
    collect "$TCI_SYSROOT/Frameworks/$MAIN.framework/$MAIN"
fi
i=0
while [ $i -lt ${#QUEUE[@]} ]; do
    fw=${QUEUE[$i]}
    src="$JIT_SYSROOT/Frameworks/$fw.framework"
    # TCI-only deps (rare) come from the TCI sysroot.
    [ -d "$src" ] || src="$TCI_SYSROOT/Frameworks/$fw.framework"
    [ -d "$src" ] || { echo "error: dependency $fw.framework not found" >&2; exit 1; }
    collect "$src/$fw"
    i=$((i + 1))
done

copy_fw () { rsync -a --delete "$1/" "$OUT_DIR/$2.framework/"; }

# 1. JIT build under its own name.
copy_fw "$JIT_SYSROOT/Frameworks/$MAIN.framework" "$MAIN"
# 2. dependencies (shared by both builds; same sources/versions).
for fw in ${QUEUE[@]+"${QUEUE[@]}"}; do
    src="$JIT_SYSROOT/Frameworks/$fw.framework"
    [ -d "$src" ] || src="$TCI_SYSROOT/Frameworks/$fw.framework"
    copy_fw "$src" "$fw"
done
# 3. TCI build renamed to <MAIN>-tci so both can live in one bundle.
if [ -n "$TCI_SYSROOT" ]; then
    T="$MAIN-tci"
    copy_fw "$TCI_SYSROOT/Frameworks/$MAIN.framework" "$T"
    mv "$OUT_DIR/$T.framework/$MAIN" "$OUT_DIR/$T.framework/$T"
    install_name_tool -id "@rpath/$T.framework/$T" "$OUT_DIR/$T.framework/$T"
    /usr/libexec/PlistBuddy -c "Set :CFBundleExecutable $T" "$OUT_DIR/$T.framework/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.vahid.virtualpc.qemu-tci" "$OUT_DIR/$T.framework/Info.plist"
fi

# 4. strip any stale signatures and sign with the app's identity.
#    Frameworks need no entitlements; they are inherited from the app.
if [ -n "$SIGN_ID" ]; then
    for fw in "$OUT_DIR"/*.framework; do
        codesign --force --sign "$SIGN_ID" --timestamp=none --generate-entitlement-der "$fw"
    done
else
    echo "warning: no signing identity; frameworks left unsigned" >&2
fi
echo "embedded: $MAIN ${TCI_SYSROOT:+$MAIN-tci} + ${#QUEUE[@]} dependency frameworks"
