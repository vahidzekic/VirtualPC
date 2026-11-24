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
# The audio patch's qemu.symbols hunk sits on top of the JIT patch, so order matters.
if ! grep -q "VirtualPC:" "$UTM_QEMU_PATCH"; then
  cat "$HERE/patches/qemu-ios-jit-region.patch" "$HERE/patches/qemu-ios-cross-exe-wrapper.patch" >> "$UTM_QEMU_PATCH"
fi
if ! grep -q "coreaudio-ios.m" "$UTM_QEMU_PATCH"; then
  cat "$HERE/patches/qemu-ios-coreaudio.patch" >> "$UTM_QEMU_PATCH"
fi
# Native iOS audio: UTM builds iOS QEMU with --disable-coreaudio (its iOS app plays sound through
# SPICE instead). We need the coreaudio audiodev (patches/qemu-ios-coreaudio.patch, RemoteIO).
# UTM renamed Scripts/ to scripts/; macOS is case-insensitive, but be explicit.
BD="scripts/build_dependencies.sh"; [ -f "$BD" ] || BD="Scripts/build_dependencies.sh"
sed -i '' 's/ --disable-coreaudio / /' "$BD"
shift || true
exec "./$BD" -p "$PLATFORM" -a arm64 "$@"
