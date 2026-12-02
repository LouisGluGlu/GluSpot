#!/bin/bash
# Builds an unsigned IPA for self-signing (AltStore, SideStore, Sideloadly).
set -euo pipefail
cd "$(dirname "$0")/.."
xcodebuild -project GluSpot.xcodeproj -scheme GluSpot -configuration Release -sdk iphoneos \
  -destination 'generic/platform=iOS' -derivedDataPath build/dd CODE_SIGNING_ALLOWED=NO build
rm -rf build/Payload build/GluSpot-unsigned.ipa
mkdir -p build/Payload
cp -R build/dd/Build/Products/Release-iphoneos/GluSpot.app build/Payload/
(cd build && zip -qry GluSpot-unsigned.ipa Payload)
ls -lh build/GluSpot-unsigned.ipa
