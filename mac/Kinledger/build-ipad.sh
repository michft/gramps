#!/bin/bash
set -euo pipefail
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
cd "$(dirname "$0")"
source ./build-config.sh
for platform in iphoneos iphonesimulator; do
    target=arm64-apple-ios27.0
    name=iPhoneOS
    if [[ $platform == iphonesimulator ]]; then
        target="$(uname -m)-apple-ios27.0-simulator"
        name=iPhoneSimulator
    fi
    app="$out/$platform/Kinledger.app"
    mkdir -p "$app"
    sdk=$(xcrun --sdk "$platform" --show-sdk-path)
    SDKROOT="$sdk" xcrun --sdk "$platform" swiftc -sdk "$sdk" -target "$target" -module-cache-path "$PWD/$out/cache" \
        -swift-version 6 ./*.swift -o "$app/Kinledger"
    cp ../../example/gedcom/sample.ged "$app/Sample.ged"
    plist="$app/Info.plist"
    write_app_plist "$plist"
    plutil -remove LSMinimumSystemVersion "$plist"
    plutil -remove CFBundleIconFile "$plist"
    plutil -insert MinimumOSVersion -string 27.0 "$plist"
    plutil -insert UIDeviceFamily -json '[2]' "$plist"
    plutil -insert CFBundleSupportedPlatforms -json "[\"$name\"]" "$plist"
    plutil -insert UILaunchScreen -json '{}' "$plist"
    plutil -insert UIFileSharingEnabled -bool YES "$plist"
    plutil -insert LSSupportsOpeningDocumentsInPlace -bool YES "$plist"
    plutil -insert UISupportedInterfaceOrientations -json '["UIInterfaceOrientationPortrait","UIInterfaceOrientationPortraitUpsideDown","UIInterfaceOrientationLandscapeLeft","UIInterfaceOrientationLandscapeRight"]' "$plist"
    plutil -lint "$plist"
    codesign --force --sign - "$app"
    codesign --verify --strict "$app"
done
