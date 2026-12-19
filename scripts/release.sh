#!/bin/bash
# Builds Ampleroom, signs it with Developer ID, notarizes it with Apple and packages a DMG.
# Needs: xcodegen, the asc CLI signed in (asc auth status), and Xcode signed in to the team
# (Xcode › Settings › Accounts). Developer ID signing uses Apple's cloud-managed certificate,
# so no local Developer ID certificate is required. If one is in the keychain, the DMG is signed with it too.
# Output: build/release/Ampleroom-<version>.dmg
set -euo pipefail
cd "$(dirname "$0")/.."

APP=Ampleroom
TEAM=XLTS45VX9W
BUILD=build
OUT=$BUILD/release

step() { printf '\n\033[1m▸ %s\033[0m\n' "$*"; }
fail() { printf '\033[31m✗ %s\033[0m\n' "$*" >&2; exit 1; }

step "Checking tools"
asc auth status >/dev/null 2>&1 || fail "asc is not signed in. Run: asc auth login"
LOCAL_ID=$(security find-identity -v -p codesigning | grep "Developer ID Application" | grep "($TEAM)" | head -1 | sed -E 's/.*"(.*)"/\1/' || true)
echo "Local Developer ID certificate: ${LOCAL_ID:-none (cloud signing only)}"

step "Generating project"
xcodegen generate --quiet
VERSION=$(grep -E '^\s+MARKETING_VERSION:' project.yml | head -1 | sed -E 's/.*"(.*)".*/\1/')
echo "Version $VERSION"

step "Archiving (Release)"
rm -rf "$BUILD/$APP.xcarchive" "$BUILD/export" "$OUT"
mkdir -p "$OUT"
xcodebuild -project "$APP.xcodeproj" -scheme "$APP" -configuration Release \
  -archivePath "$BUILD/$APP.xcarchive" -destination "generic/platform=macOS" -allowProvisioningUpdates archive -quiet

step "Exporting with Developer ID"
xcodebuild -exportArchive -archivePath "$BUILD/$APP.xcarchive" \
  -exportOptionsPlist scripts/ExportOptions.plist -exportPath "$BUILD/export" -allowProvisioningUpdates -quiet
APP_PATH="$BUILD/export/$APP.app"

step "Verifying signature"
codesign --verify --deep --strict --verbose=2 "$APP_PATH"
codesign -dvv "$APP_PATH" 2>&1 | grep -E "Authority=Developer ID Application|Timestamp=|flags=.*runtime" \
  || fail "Signature is missing Developer ID, a secure timestamp or the hardened runtime."

notarize() {
  local file=$1
  echo "Submitting $(basename "$file") to Apple (usually 1–10 minutes)…"
  local result status id
  result=$(asc notarization submit --file "$file" --wait --timeout 1h --output json)
  status=$(printf '%s' "$result" | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d.get("status") or d.get("data",{}).get("attributes",{}).get("status",""))')
  id=$(printf '%s' "$result" | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d.get("id") or d.get("submissionId") or d.get("data",{}).get("id",""))')
  echo "Status: $status (submission $id)"
  if [ "$status" != "Accepted" ]; then
    asc notarization log --id "$id" || true
    fail "Notarization was not accepted."
  fi
}

step "Notarizing the app"
asc notarization package --file "$APP_PATH" --output-path "$BUILD/$APP-notarize.zip" >/dev/null
notarize "$BUILD/$APP-notarize.zip"
xcrun stapler staple -q "$APP_PATH"
rm -f "$BUILD/$APP-notarize.zip"

step "Building the disk image"
DMG="$OUT/$APP-$VERSION.dmg"
STAGE=$(mktemp -d)
cp -R "$APP_PATH" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "$APP" -srcfolder "$STAGE" -ov -format UDZO "$DMG" -quiet
rm -rf "$STAGE"
if [ -n "$LOCAL_ID" ]; then codesign --sign "$LOCAL_ID" --timestamp "$DMG"; fi

step "Notarizing the disk image"
notarize "$DMG"
xcrun stapler staple -q "$DMG"

step "Checking Gatekeeper accepts it"
spctl --assess --type execute --verbose=2 "$APP_PATH"
if [ -n "$LOCAL_ID" ]; then spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"; fi
xcrun stapler validate "$DMG"

shasum -a 256 "$DMG" | tee "$DMG.sha256"
step "Done: $DMG"
