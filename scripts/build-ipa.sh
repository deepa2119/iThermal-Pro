#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
command -v xcodebuild >/dev/null || { echo "Run this on a macOS Xcode host."; exit 1; }
command -v xcodegen >/dev/null || { echo "Install XcodeGen first."; exit 1; }
xcodegen generate --spec project.yml
rm -rf build/DerivedData build/Payload build/release
mkdir -p build/release
xcodebuild -project iThermalPro.xcodeproj -scheme iThermalPro \
  -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" ARCHS=arm64 ONLY_ACTIVE_ARCH=NO build
app="build/DerivedData/Build/Products/Release-iphoneos/iThermalPro.app"
test -f "$app/Info.plist"
test -f "$app/iThermalPro"
# Never distribute an embedded developer profile.
test ! -e "$app/embedded.mobileprovision"
mkdir -p build/Payload
ditto "$app" build/Payload/iThermalPro.app
(
  cd build
  /usr/bin/zip -qry release/iThermalPro-unsigned.ipa Payload
)
python3 scripts/verify_ipa.py build/release/iThermalPro-unsigned.ipa
(
  cd build/release
  shasum -a 256 iThermalPro-unsigned.ipa > SHA256SUMS.txt
)
