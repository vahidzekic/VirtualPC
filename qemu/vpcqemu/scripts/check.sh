#!/bin/bash
# Compile-check the C layer for iOS arm64 and type-check the Swift wrapper.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
( cd VPCQemuC && xcrun --sdk iphoneos clang -arch arm64 -miphoneos-version-min=17.0 \
    -Wall -Wextra -Werror -c vpcqemu.c -o "$OUT/vpcqemu.o" )
echo "vpcqemu.c: OK (iphoneos arm64, -Wall -Wextra -Werror)"
xcrun --sdk iphoneos swiftc -typecheck -target arm64-apple-ios17.0 -I VPCQemuC swift/VPCQemu.swift
echo "VPCQemu.swift: OK"
rm -rf "$OUT"
