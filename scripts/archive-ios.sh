#!/usr/bin/env bash
# Archive + export iOS .ipa for App Store Connect upload.
#
# Why this script exists: HaishinKit 1.9.9 contains a `throws` initializer
# whose SIL trips a Swift compiler ownership-verifier crash at -O on
# Xcode 26. Xcode UI Archive uses SPM's per-package config map and ignores
# project-level SWIFT_OPTIMIZATION_LEVEL overrides, so the GUI archive
# fails. xcodebuild on the CLI does apply the override across all SPM
# packages, which is what this script does.
#
# Prerequisites (one-time, done in Xcode):
#   1. Open ios/App/App.xcodeproj in Xcode.
#   2. App target → Signing & Capabilities → pick your Team.
#   3. + Capability → In-App Purchase.
#   4. Build once (Cmd-B) so Xcode requests a Distribution profile.
#
# Then run:  ./scripts/archive-ios.sh

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT/build/ios"
ARCHIVE_PATH="$BUILD_DIR/App.xcarchive"
EXPORT_PATH="$BUILD_DIR/export"
EXPORT_OPTIONS="$ROOT/scripts/ExportOptions.plist"

cd "$ROOT"

# Activate Node 22 (Capacitor CLI requires it)
export NVM_DIR="$HOME/.nvm"
# shellcheck disable=SC1091
. "$NVM_DIR/nvm.sh"
nvm use 22 >/dev/null

echo "==> Building web bundle"
npm run build

echo "==> Syncing Capacitor iOS"
npx cap sync ios

echo "==> Cleaning previous archive"
rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"

echo "==> Archiving (this takes 3-8 minutes)"
xcodebuild \
    -project "$ROOT/ios/App/App.xcodeproj" \
    -scheme App \
    -sdk iphoneos \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -archivePath "$ARCHIVE_PATH" \
    SWIFT_OPTIMIZATION_LEVEL=-Onone \
    -allowProvisioningUpdates \
    archive | xcbeautify --quiet 2>/dev/null || \
xcodebuild \
    -project "$ROOT/ios/App/App.xcodeproj" \
    -scheme App \
    -sdk iphoneos \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -archivePath "$ARCHIVE_PATH" \
    SWIFT_OPTIMIZATION_LEVEL=-Onone \
    -allowProvisioningUpdates \
    archive

echo "==> Exporting .ipa"
xcodebuild \
    -exportArchive \
    -archivePath "$ARCHIVE_PATH" \
    -exportPath "$EXPORT_PATH" \
    -exportOptionsPlist "$EXPORT_OPTIONS" \
    -allowProvisioningUpdates

IPA="$(find "$EXPORT_PATH" -name '*.ipa' | head -1)"
echo ""
echo "✔  Archive ready: $ARCHIVE_PATH"
echo "✔  IPA ready:     $IPA"
echo ""
echo "Next: upload to App Store Connect with one of:"
echo "  • Transporter.app (drag the .ipa onto it)  — easiest"
echo "  • xcrun altool --upload-app --type ios --file \"$IPA\" --apiKey <KEY_ID> --apiIssuer <ISSUER_ID>"
