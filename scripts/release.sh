#!/bin/bash
# Builds Ampleroom, signs it with Developer ID, notarizes it with Apple and packages a DMG.
# Needs: xcodegen, the asc CLI signed in (asc auth status), and Xcode signed in to the team
# (Xcode › Settings › Accounts). Developer ID signing uses Apple's cloud-managed certificate,
# so no local Developer ID certificate is required. If one is in the keychain, the DMG is signed with it too.
# Output: build/release/Ampleroom-<version>.dmg, and docs/appcast.xml updated for Sparkle.
# The Sparkle signing key must be in the login keychain (account "ampleroom"; see README).
set -euo pipefail
cd "$(dirname "$0")/.."

APP=Ampleroom
TEAM=XLTS45VX9W
BUILD=build
OUT=$BUILD/release
PACKAGES=$BUILD/SourcePackages
SPARKLE_ACCOUNT=ampleroom
# Where release DMGs are downloaded from. Each release gets its own folder: <prefix>v<version>/
DOWNLOAD_PREFIX=${DOWNLOAD_PREFIX:-https://github.com/st3k0/ampleroom/releases/download/}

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
grep -q "<sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>" docs/appcast.xml 2>/dev/null \
  && fail "Version $VERSION is already in docs/appcast.xml. Bump MARKETING_VERSION and CURRENT_PROJECT_VERSION in project.yml."
xcodebuild -resolvePackageDependencies -project "$APP.xcodeproj" -scheme "$APP" -clonedSourcePackagesDirPath "$PACKAGES" -quiet
SPARKLE_BIN="$PACKAGES/artifacts/sparkle/Sparkle/bin"
"$SPARKLE_BIN/generate_keys" --account "$SPARKLE_ACCOUNT" -p >/dev/null 2>&1 \
  || fail "No Sparkle signing key in the keychain (account $SPARKLE_ACCOUNT). See README › Release."

step "Archiving (Release)"
rm -rf "$BUILD/$APP.xcarchive" "$BUILD/export" "$OUT"
mkdir -p "$OUT"
xcodebuild -project "$APP.xcodeproj" -scheme "$APP" -configuration Release \
  -archivePath "$BUILD/$APP.xcarchive" -destination "generic/platform=macOS" -allowProvisioningUpdates \
  -clonedSourcePackagesDirPath "$PACKAGES" AMPLEROOM_UPDATES=YES archive -quiet

step "Exporting with Developer ID"
xcodebuild -exportArchive -archivePath "$BUILD/$APP.xcarchive" \
  -exportOptionsPlist scripts/ExportOptions.plist -exportPath "$BUILD/export" -allowProvisioningUpdates -quiet
APP_PATH="$BUILD/export/$APP.app"

step "Verifying signature"
codesign --verify --deep --strict --verbose=2 "$APP_PATH"
codesign -dvv "$APP_PATH" 2>&1 | grep -E "Authority=Developer ID Application|Timestamp=|flags=.*runtime" \
  || fail "Signature is missing Developer ID, a secure timestamp or the hardened runtime."
[ "$(/usr/libexec/PlistBuddy -c 'Print :AmpleroomUpdates' "$APP_PATH/Contents/Info.plist")" = YES ] \
  || fail "Auto-update is not turned on in this build."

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

step "Updating the Sparkle appcast"
# generate_appcast keeps the entries already in docs/appcast.xml and adds this version, signed with the keychain key.
WORK="$BUILD/appcast"
rm -rf "$WORK"; mkdir -p "$WORK" docs
cp "$DMG" "$WORK/"
cp "$DMG" "$OUT/$APP.dmg"   # stable name, so the website can link to releases/latest/download/Ampleroom.dmg
if [ -f "release-notes/$VERSION.md" ]; then cp "release-notes/$VERSION.md" "$WORK/$APP-$VERSION.md"; fi
"$SPARKLE_BIN/generate_appcast" --account "$SPARKLE_ACCOUNT" --maximum-versions 0 --embed-release-notes \
  --download-url-prefix "${DOWNLOAD_PREFIX}v$VERSION/" -o docs/appcast.xml "$WORK"
rm -rf "$WORK"
grep -q "sparkle:edSignature" docs/appcast.xml || fail "The appcast entry is not signed."

step "Done: $DMG"
cat <<EOF
To publish:
  1. git push && gh release create v$VERSION "$DMG" "$DMG.sha256" "$OUT/$APP.dmg" --target main --title "Ampleroom $VERSION" --notes-file release-notes/$VERSION.md
  2. git add docs/appcast.xml && git commit -m "Appcast: $VERSION" && git push   (GitHub Pages serves it)
Upload the DMG before pushing the appcast, or apps will be offered an update they can't download yet.
EOF
