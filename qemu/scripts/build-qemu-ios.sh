#!/bin/bash
# Build UTM's QEMU fork + deps for iOS arm64.
# Usage: qemu/scripts/build-qemu-ios.sh [ios|ios-tci]
set -euo pipefail
PLATFORM="${1:-ios}"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
BREW="$(brew --prefix)"
export PATH="$HERE/venv/bin:$BREW/opt/bison/bin:$BREW/opt/flex/bin:$BREW/opt/gettext/bin:$PATH"
[ -d "$HERE/venv" ] || { python3 -m venv "$HERE/venv"; "$HERE/venv/bin/pip" install -q six pyparsing setuptools pyyaml distlib mako packaging; }
[ -d "$HERE/UTM" ] || git clone --depth 1 https://github.com/utmapp/UTM.git "$HERE/UTM"
cd "$HERE/UTM"
# Add VirtualPC's QEMU patches on top of UTM's (applied when QEMU is unpacked).
UTM_QEMU_PATCH="patches/$(basename "$(grep '^QEMU_SRC=' patches/sources | cut -d'"' -f2)" | sed 's/\.tar\..*//').patch"
# (audio patch is inactive while UTM passes --disable-coreaudio; not applied)
if ! grep -q "VirtualPC:" "$UTM_QEMU_PATCH"; then
  cat "$HERE/patches/qemu-ios-jit-region.patch" "$HERE/patches/qemu-ios-cross-exe-wrapper.patch" >> "$UTM_QEMU_PATCH"
fi
shift || true
exec ./Scripts/build_dependencies.sh -p "$PLATFORM" -a arm64 "$@"
