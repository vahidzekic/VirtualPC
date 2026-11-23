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

# Non-system deps: absolute sysroot paths and @rpath/ names (resolved in the sysroot).
deps_of() { otool -L "$1" | tail -n +2 | awk '{print $1}' | grep -E "^$SYSROOT/lib/|^@rpath/" || true; }
resolve() {
    case "$1" in
    @rpath/*.framework/*) local fw=${1#@rpath/}; echo "$SYSROOT/Frameworks/${fw%%/*}" ;;
    @rpath/*) echo "$SYSROOT/lib/${1#@rpath/}" ;;
    *) echo "$1" ;;
    esac
}

QUEUE=()
for t in "${TARGETS[@]}"; do QUEUE+=("$SYSROOT/lib/libqemu-$t.dylib"); done
SEEN=" "
i=0
while [ $i -lt ${#QUEUE[@]} ]; do
    f=$(resolve "${QUEUE[$i]}"); i=$((i + 1))
    if [[ "$f" == *.framework ]]; then
        # @rpath/X.framework/X: keep it as a framework next to the dylibs (same rpath dir)
        name=$(basename "$f")
        [[ "$SEEN" == *" $name "* ]] && continue
        SEEN="$SEEN$name "
        [ -d "$f" ] || { echo "missing: $f" >&2; exit 1; }
        rsync -a "$f/" "$OUT/lib/$name/"
        bin="$f/${name%.framework}"
        for d in $(deps_of "$bin"); do QUEUE+=("$d"); done
        continue
    fi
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
        [[ "$d" == @rpath/* ]] && continue
        install_name_tool -change "$d" "@rpath/$(basename "$d")" "$lib" 2>/dev/null
    done
    strip -x "$lib" 2>/dev/null || true
    codesign --remove-signature "$lib" 2>/dev/null || true
done

rsync -a "$SYSROOT/share/qemu/" "$OUT/share/qemu/"

# sanity: every @rpath dep is present in lib/
for lib in "$OUT"/lib/*.dylib "$OUT"/lib/*.framework/*; do
    [ -f "$lib" ] && file "$lib" | grep -q Mach-O || continue
    for d in $(otool -L "$lib" | tail -n +2 | awk '{print $1}' | grep '^@rpath/'); do
        [ -e "$OUT/lib/${d#@rpath/}" ] || { echo "error: $lib needs $d, not packaged" >&2; exit 1; }
    done
done
# sanity: no absolute sysroot paths left
if otool -L "$OUT"/lib/*.dylib | grep -q "$SYSROOT"; then
    echo "error: absolute sysroot path left in a dylib" >&2; exit 1
fi
echo "packaged $(ls "$OUT/lib" | wc -l | tr -d ' ') dylibs ($(du -sh "$OUT/lib" | cut -f1)) + share/qemu into $OUT"
