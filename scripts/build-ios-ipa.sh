#!/usr/bin/env bash
# Build an UNSIGNED iOS IPA on macOS with Xcode 26 (iOS 26 SDK).
# Adapted from the ldjx7/multi-agent-account-manager iOS build flow:
# xcodebuild archive without signing, then package Payload/*.app as .ipa.
set -euo pipefail

APP_NAME="Muse Spaces"
SCHEME="MuseSpaces"
ARCHIVE="build/MuseSpaces.xcarchive"
IPA="build/MuseSpaces-unsigned.ipa"

mkdir -p build/Payload
xcodebuild -project MuseSpaces.xcodeproj -scheme "$SCHEME" \
  -configuration Release -sdk iphoneos \
  -archivePath "$ARCHIVE" archive \
  CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO

cp -R "$ARCHIVE/Products/Applications/$APP_NAME.app" build/Payload/
cd build && zip -qr MuseSpaces-unsigned.ipa Payload
echo "Built: $IPA"
