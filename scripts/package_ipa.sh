#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT/build"
APP="$BUILD_DIR/Build/Products/Release-iphoneos/SubStore.app"
OUT="$ROOT/output"
rm -rf "$OUT"
mkdir -p "$OUT/Payload"
cp -R "$APP" "$OUT/Payload/SubStore.app"
cd "$OUT"
zip -qry "SubStore.ipa" Payload
rm -rf Payload
shasum -a 256 SubStore.ipa > SubStore.ipa.sha256
