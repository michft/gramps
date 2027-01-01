#!/bin/bash
set -euo pipefail
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
cd "$(dirname "$0")"
source ./build-config.sh
app="$out/Kinledger.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
sdk="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
flags=(-sdk "$sdk" -target "$(uname -m)-apple-macosx27.0" -module-cache-path "$PWD/$out/cache" -swift-version 6)
xcrun swiftc "${flags[@]}" Tree.swift TreeFile.swift ZEDCOM.swift GEDCOMText.swift PAF3.swift PAF5.swift GrampsXML.swift \
    Tests/{Tree,ZEDCOM,GEDCOMText,PAF3,PAF5,GrampsXML}Tests.swift -o "$out/tree-tests"
"$out/tree-tests"
xcrun swiftc "${flags[@]}" MetalChart.swift Tests/MetalTests.swift -o "$out/metal-tests"
"$out/metal-tests"
xcrun swiftc "${flags[@]}" ./*.swift -o "$app/Contents/MacOS/Kinledger"
write_app_plist "$app/Contents/Info.plist"
cp ../gramps.icns "$app/Contents/Resources/"
cp ../../example/gedcom/sample.ged "$app/Contents/Resources/Sample.ged"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
