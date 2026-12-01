#!/bin/bash
# Xcode build faza: u Release (TestFlight/App Store, NO_JIT) iz Info.plist-a uklanja ono što
# App Store verzija ne koristi, da App Review ne bi tražio objašnjenje:
#   LSApplicationQueriesSchemes (stikdebug)  - JIT preko StikDebug-a postoji samo u Debug/sideload verziji
#   UIBackgroundModes (audio)                - tihi zvuk u pozadini je isključen u NO_JIT (Guideline 2.5.4)
# Debug ostaje nepromenjen.
set -euo pipefail
[[ "${CONFIGURATION:-}" == "Release" ]] || exit 0
PLIST="$TARGET_BUILD_DIR/$INFOPLIST_PATH"
for key in LSApplicationQueriesSchemes UIBackgroundModes; do
  /usr/libexec/PlistBuddy -c "Delete :$key" "$PLIST" 2>/dev/null || true
done
echo "note: App Store Info.plist: uklonjeni LSApplicationQueriesSchemes i UIBackgroundModes"
