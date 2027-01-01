#!/usr/bin/env bash
set -euo pipefail
app="build/Build/Products/Release-iphoneos/TDatSign.app"
test -d "$app"
test -f "$app/TDatSign"
test -f "$app/Info.plist"
rm -rf build/Package
mkdir -p build/Package/Payload
cp -R "$app" build/Package/Payload/
find build/Package -name '*.dSYM' -type d -prune -exec rm -rf {} +
rm -f build/TDatSign-unsigned.ipa
(
  cd build/Package
  /usr/bin/zip -q -r -y ../TDatSign-unsigned.ipa Payload
)
unzip -tq build/TDatSign-unsigned.ipa
shasum -a 256 build/TDatSign-unsigned.ipa
