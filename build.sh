#!/bin/bash
# Builds Lindero on a Mac with Xcode, without an Xcode project.
#   ./build.sh        build/Lindero.ipa for the iPad, unsigned: the installer signs it
#   ./build.sh sim    build/sim/Lindero.app for the iPad simulator
set -euo pipefail
cd "$(dirname "$0")"

if [ "${1:-}" = sim ]; then
    sdk=iphonesimulator; target="$(uname -m)-apple-ios18.4-simulator"; app=build/sim/Lindero.app
else
    sdk=iphoneos; target=arm64-apple-ios18.4; app=build/ipa/Payload/Lindero.app
fi
rm -rf "$app" && mkdir -p "$app"
log=build/compile-$sdk.log

xcrun --sdk "$sdk" swiftc Sources/*.swift -o "$app/Lindero" -module-name Lindero \
    -target "$target" -swift-version 5 -parse-as-library -O -whole-module-optimization 2>&1 | tee "$log"
# A delegate method with a slightly wrong signature compiles, but is never called.
if grep -q "nearly matches" "$log"; then echo "A delegate method would never be called, see above"; exit 1; fi

cp ios/Info.plist ios/Icons/*.png "$app/"
plutil -replace CFBundleVersion -string "${BUILD_NUMBER:-1}" "$app/Info.plist"
plutil -convert binary1 "$app/Info.plist"
codesign --force --sign - "$app"

if [ "$sdk" = iphoneos ]; then
    rm -f build/Lindero.ipa
    (cd build/ipa && zip -qry ../Lindero.ipa Payload)
    ls -l build/Lindero.ipa
fi
