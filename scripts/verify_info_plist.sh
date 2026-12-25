#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
  echo "Usage: $0 <Info.plist|app.ipa> [label]" >&2
  exit 64
fi

INPUT="$1"
LABEL="${2:-$INPUT}"
PLIST="$INPUT"
TEMP_DIR=""

cleanup() {
  if [[ -n "$TEMP_DIR" && -d "$TEMP_DIR" ]]; then
    rm -rf "$TEMP_DIR"
  fi
}
trap cleanup EXIT

fail() {
  echo "Info.plist verification failed for $LABEL: $*" >&2
  exit 1
}

if [[ "$INPUT" == *.ipa ]]; then
  [[ -f "$INPUT" ]] || fail "IPA does not exist: $INPUT"
  TEMP_DIR="$(mktemp -d)"
  unzip -q "$INPUT" "Payload/SubStore.app/Info.plist" -d "$TEMP_DIR" \
    || fail "could not extract Payload/SubStore.app/Info.plist"
  PLIST="$TEMP_DIR/Payload/SubStore.app/Info.plist"
fi

[[ -f "$PLIST" ]] || fail "plist does not exist: $PLIST"
plutil -lint "$PLIST" >/dev/null || fail "plist is invalid"

read_key() {
  /usr/libexec/PlistBuddy -c "Print :$1" "$PLIST" 2>/dev/null
}

require_key() {
  local key="$1"
  local value
  value="$(read_key "$key")" || fail "missing required key $key"
  [[ -n "$value" ]] || fail "required key $key is empty"
}

require_value() {
  local key="$1"
  local expected="$2"
  local actual
  actual="$(read_key "$key")" || fail "missing required key $key"
  [[ "$actual" == "$expected" ]] \
    || fail "$key must be '$expected', got '$actual'"
}

require_absent() {
  local key="$1"
  if read_key "$key" >/dev/null; then
    fail "$key must be absent because it overrides NSAllowsArbitraryLoads on modern iOS"
  fi
}

require_value "NSAppTransportSecurity:NSAllowsArbitraryLoads" "true"
require_absent "NSAppTransportSecurity:NSAllowsLocalNetworking"
require_absent "NSAppTransportSecurity:NSAllowsArbitraryLoadsForMedia"
require_absent "NSAppTransportSecurity:NSAllowsArbitraryLoadsInWebContent"

require_key "NSLocalNetworkUsageDescription"
require_key "UIApplicationSceneManifest:UISceneConfigurations:UIWindowSceneSessionRoleApplication:0:UISceneDelegateClassName"
require_key "UISupportedInterfaceOrientations:0"
require_value "CFBundleURLTypes:0:CFBundleURLSchemes:0" "substoreios"
require_key "CFBundleDevelopmentRegion"
require_key "CFBundleExecutable"
require_key "CFBundleIdentifier"
require_key "CFBundleShortVersionString"
require_key "CFBundleVersion"

echo "Info.plist verification passed for $LABEL ($PLIST)"
