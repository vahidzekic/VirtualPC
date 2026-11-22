#!/bin/bash
# Package QEMU dylibs from a UTM-built sysroot into a self-contained folder
# the app can embed:
#   <out>/lib/libqemu-<target>.dylib + every non-system dependency dylib,
#   install names rewritten to @rpath/<name>, local symbols stripped
#   <out>/share/qemu  (firmware: edk2-*.fd, bios-256k.bin, vgabios, roms, keymaps)
#
# Usage: package-qemu-dist.sh <sysroot> <out> [target ...]
#   default targets: aarch64-softmmu i386-softmmu x86_64-softmmu
# The app adds @executable_path/Frameworks (or wherever it copies lib/) to its
# rpath and signs the dylibs with its own identity.
set -euo pipefail
SYSROOT=$(cd "${1:?sysroot}" && pwd)
OUT=${2:?out dir}
shift 2
TARGETS=("$@")
[ ${#TARGETS[@]} -gt 0 ] || TARGETS=(aarch64-softmmu i386-softmmu x86_64-softmmu)

rm -rf "$OUT"
mkdir -p "$OUT/lib" "$OUT/share"
OUT=$(cd "$OUT" && pwd)

deps_of() { otool -L "$1" | tail -n +2 | awk '{print $1}' | grep "^$SYSROOT/lib/" || true; }

QUEUE=()
for t in "${TARGETS[@]}"; do QUEUE+=("$SYSROOT/lib/libqemu-$t.dylib"); done
SEEN=" "
i=0
while [ $i -lt ${#QUEUE[@]} ]; do
    f=${QUEUE[$i]}; i=$((i + 1))
    real=$(cd "$(dirname "$f")" && pwd -P)/$(basename "$f")
    name=$(basename "$f")
    [[ "$SEEN" == *" $name "* ]] && continue
    SEEN="$SEEN$name "
    [ -f "$real" ] || { echo "missing: $f" >&2; exit 1; }
    cp -L "$f" "$OUT/lib/$name"
    for d in $(deps_of "$f"); do QUEUE+=("$d"); done
done

for lib in "$OUT"/lib/*.dylib; do
    name=$(basename "$lib")
    chmod u+w "$lib"
    install_name_tool -id "@rpath/$name" "$lib" 2>/dev/null
    for d in $(deps_of "$lib"); do
        install_name_tool -change "$d" "@rpath/$(basename "$d")" "$lib" 2>/dev/null
    done
    strip -x "$lib" 2>/dev/null || true
    codesign --remove-signature "$lib" 2>/dev/null || true
done

rsync -a "$SYSROOT/share/qemu/" "$OUT/share/qemu/"

# sanity: no absolute sysroot paths left
if otool -L "$OUT"/lib/*.dylib | grep -q "$SYSROOT"; then
    echo "error: absolute sysroot path left in a dylib" >&2; exit 1
fi
echo "packaged $(ls "$OUT/lib" | wc -l | tr -d ' ') dylibs ($(du -sh "$OUT/lib" | cut -f1)) + share/qemu into $OUT"
