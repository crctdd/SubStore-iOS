#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/Build/Products/Release-iphoneos/SubStore.app"
ICONSET="$ROOT/SubStore/Assets.xcassets/AppIcon.appiconset"
PLIST="$APP/Info.plist"

[[ -d "$APP" ]] || { echo "ERROR: app bundle missing: $APP" >&2; exit 1; }
[[ -f "$PLIST" ]] || { echo "ERROR: built Info.plist missing: $PLIST" >&2; exit 1; }

# Always install explicit icon PNG fallbacks into the final .app.
# This makes the unsigned/sideloaded IPA independent of Assets.car behavior.
cp "$ICONSET/AppIcon-60@2x.png" "$APP/AppIcon60x60@2x.png"
cp "$ICONSET/AppIcon-60@3x.png" "$APP/AppIcon60x60@3x.png"
cp "$ICONSET/AppIcon-76.png" "$APP/AppIcon76x76.png"
cp "$ICONSET/AppIcon-76@2x.png" "$APP/AppIcon76x76@2x.png"
cp "$ICONSET/AppIcon-83.5@2x.png" "$APP/AppIcon83.5x83.5@2x.png"

# Top-level legacy fallback.
/usr/libexec/PlistBuddy -c 'Delete :CFBundleIconFiles' "$PLIST" 2>/dev/null || true
/usr/libexec/PlistBuddy -c 'Add :CFBundleIconFiles array' "$PLIST"
/usr/libexec/PlistBuddy -c 'Add :CFBundleIconFiles:0 string AppIcon60x60' "$PLIST"

# iPhone icon dictionary. Rebuild it so TrollStore/sideload installs can resolve
# the actual PNG files even if actool did not emit Assets.car.
/usr/libexec/PlistBuddy -c 'Delete :CFBundleIcons' "$PLIST" 2>/dev/null || true
/usr/libexec/PlistBuddy -c 'Add :CFBundleIcons dict' "$PLIST"
/usr/libexec/PlistBuddy -c 'Add :CFBundleIcons:CFBundlePrimaryIcon dict' "$PLIST"
/usr/libexec/PlistBuddy -c 'Add :CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconFiles array' "$PLIST"
/usr/libexec/PlistBuddy -c 'Add :CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconFiles:0 string AppIcon60x60' "$PLIST"

# iPad fallback dictionary (target family also includes iPad).
/usr/libexec/PlistBuddy -c 'Delete :CFBundleIcons~ipad' "$PLIST" 2>/dev/null || true
/usr/libexec/PlistBuddy -c 'Add :CFBundleIcons~ipad dict' "$PLIST"
/usr/libexec/PlistBuddy -c 'Add :CFBundleIcons~ipad:CFBundlePrimaryIcon dict' "$PLIST"
/usr/libexec/PlistBuddy -c 'Add :CFBundleIcons~ipad:CFBundlePrimaryIcon:CFBundleIconFiles array' "$PLIST"
/usr/libexec/PlistBuddy -c 'Add :CFBundleIcons~ipad:CFBundlePrimaryIcon:CFBundleIconFiles:0 string AppIcon60x60' "$PLIST"
/usr/libexec/PlistBuddy -c 'Add :CFBundleIcons~ipad:CFBundlePrimaryIcon:CFBundleIconFiles:1 string AppIcon76x76' "$PLIST"
/usr/libexec/PlistBuddy -c 'Add :CFBundleIcons~ipad:CFBundlePrimaryIcon:CFBundleIconFiles:2 string AppIcon83.5x83.5' "$PLIST"

# If actool produced an asset catalog, keep an AppIcon name as an additional modern path.
# If it did not, do not leave a CFBundleIconName pointing at a non-existent catalog icon.
if [[ -f "$APP/Assets.car" ]]; then
  /usr/libexec/PlistBuddy -c 'Add :CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName string AppIcon' "$PLIST" 2>/dev/null || \
    /usr/libexec/PlistBuddy -c 'Set :CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName AppIcon' "$PLIST"
  echo "Assets.car present: using asset catalog + explicit PNG fallback."
else
  echo "Assets.car not present: using explicit PNG icon fallback (valid for unsigned/sideloaded IPA)."
fi

# Final verification: require actual icon PNG files and plist references, not Assets.car.
test -f "$APP/AppIcon60x60@2x.png"
test -f "$APP/AppIcon60x60@3x.png"
PHONE_ICON="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconFiles:0' "$PLIST" 2>/dev/null || true)"
if [[ "$PHONE_ICON" != "AppIcon60x60" ]]; then
  echo "ERROR: CFBundleIcons does not reference AppIcon60x60 (got '$PHONE_ICON')" >&2
  exit 1
fi

echo "Final app icon verification passed."
echo "iPhone primary icon base: $PHONE_ICON"
ls -lh "$APP"/AppIcon*.png
/usr/libexec/PlistBuddy -c 'Print :CFBundleIcons' "$PLIST" || true
