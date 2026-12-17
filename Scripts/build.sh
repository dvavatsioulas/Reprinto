#!/bin/zsh
# Builds a universal build/Reprinto.app and build/Reprinto-<version>.zip. Needs only the Xcode Command Line Tools.
set -euo pipefail
cd "${0:A:h}/.."
APP=build/Reprinto.app
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
[[ -f Resources/AppIcon.icns ]] || swift Scripts/make-icon.swift
for arch in arm64 x86_64; do
  swiftc -swift-version 6 -Osize ${=SWIFT_FLAGS:-} -parse-as-library -target $arch-apple-macos14 \
    -o build/Reprinto-$arch Sources/Reprinto/*.swift
  swiftc -swift-version 6 -Osize -target $arch-apple-macos14 \
    -o build/ReprintoHelper-$arch Sources/ReprintoHelper/main.swift
done
lipo -create build/Reprinto-{arm64,x86_64} -output "$APP/Contents/MacOS/Reprinto"
lipo -create build/ReprintoHelper-{arm64,x86_64} -output "$APP/Contents/MacOS/ReprintoHelper"
rm build/Reprinto-* build/ReprintoHelper-*
strip -x "$APP/Contents/MacOS/Reprinto" "$APP/Contents/MacOS/ReprintoHelper"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
# Sign with a stable identity when present, so macOS remembers the Documents permission across
# builds. Falls back to ad-hoc signing.
SIGNING=~/.reprinto-signing
KEYCHAIN=$SIGNING/signing.keychain-db
SIGN=(--sign -)
if [[ -f $KEYCHAIN ]]; then
  security unlock-keychain -p "$(<$SIGNING/keychain-password)" $KEYCHAIN
  trap 'security lock-keychain $KEYCHAIN' EXIT # never leave the signing key unlocked
  SIGN=(--sign "Reprinto Code Signing" --keychain $KEYCHAIN)
fi
# The helper is signed on its own: it is copied out of the app when installed.
codesign --force $SIGN --options runtime --identifier app.reprinto.helper "$APP/Contents/MacOS/ReprintoHelper"
codesign --force $SIGN --options runtime "$APP"
codesign --verify --strict "$APP"
VERSION=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
(cd build && ditto -c -k --keepParent Reprinto.app "Reprinto-$VERSION.zip")
echo "Built $APP ($(du -sh "$APP" | cut -f1)) and build/Reprinto-$VERSION.zip"
