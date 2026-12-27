#!/bin/bash
# Winify only links Apple frameworks shipped with macOS.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build dist
install_app=false
case "${1:-}" in
    test|--test) Scripts/compile.sh test; .build/WinifyTests; exit ;;
    ui-test)
        Scripts/compile.sh test
        .build/WinifyTests --manual-zoom
        .build/WinifyTests --dock-windows
        .build/WinifyTests --snapshot --interactions
        exit ;;
    snapshot) Scripts/compile.sh test; .build/WinifyTests --snapshot; exit ;;
    install) install_app=true ;;
    --no-install) ;;
    '') if [[ -f .winify-auto-install ]]; then install_app=true; fi ;;
    *) echo 'Usage: ./build.sh [install|--no-install|test|snapshot|ui-test]' >&2; exit 2 ;;
esac

identity=-
if [[ -e .winify-signing-identity || -L .winify-signing-identity ]]; then
    identity=$(cat .winify-signing-identity)
    if [[ ! "$identity" =~ ^[[:xdigit:]]{40}$ ]]; then
        echo "Invalid signing certificate fingerprint in .winify-signing-identity" >&2
        exit 1
    fi
    echo "Using the configured signing certificate for Winify and its Finder extension."
else
    echo "Using ad-hoc signatures. Run Scripts/setup-signing.sh for a persistent local identity."
fi

Scripts/compile.sh release
stage=$(mktemp -d "$PWD/.build/package.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
bundle="$stage/Winify.app"
resources="$bundle/Contents/Resources"
mkdir -p "$resources" "$bundle/Contents/MacOS" "$stage/Winify.iconset"
cp Resources/Info.plist "$bundle/Contents/"
cp .build/Winify "$bundle/Contents/MacOS/"
cp -R Resources/Licenses "$resources/"
finder="$bundle/Contents/PlugIns/WinifyFinder.appex"
mkdir -p "$finder/Contents/MacOS"
mkdir -p "$finder/Contents/Resources"
cp -R Resources/Templates "$finder/Contents/Resources/"
cp Resources/FinderInfo.plist "$finder/Contents/Info.plist"
cp .build/WinifyFinder "$finder/Contents/MacOS/"
plutil -lint "$finder/Contents/Info.plist" Resources/Finder.entitlements
codesign --force --sign "$identity" --timestamp=none --options runtime --entitlements Resources/Finder.entitlements "$finder"
swiftc -module-cache-path "$PWD/.build/SwiftCache" -swift-version 5 -target "$(uname -m)-apple-macos13.0" \
    -parse-as-library Scripts/RenderIcon.swift -o .build/RenderIcon
.build/RenderIcon Sources/Winify/Assets/Winify.png "$stage/Winify.iconset"
iconutil -c icns "$stage/Winify.iconset" -o "$resources/Winify.icns"
plutil -lint "$bundle/Contents/Info.plist" Resources/Winify.entitlements
codesign --force --sign "$identity" --timestamp=none --options runtime --entitlements Resources/Winify.entitlements "$bundle"
codesign --verify --deep --strict --verbose=2 "$bundle"
if [[ "$identity" != - ]]; then
    for item in "$finder" "$bundle"; do
        codesign --verify --strict -R="certificate leaf = H\"$identity\"" "$item"
    done
fi
out=dist/Winify.app
if [[ -e "$out" || -L "$out" ]]; then
    if [[ -L "$out" || "$(plutil -extract CFBundleIdentifier raw "$out/Contents/Info.plist")" != io.github.candy13-gh.Winify ]]; then
        echo "Unexpected item at $out" >&2
        exit 1
    fi
    mv "$out" "$stage/old.app"
fi
if ! mv "$bundle" "$out"; then
    if [[ -d "$stage/old.app" ]]; then mv "$stage/old.app" "$out"; fi
    exit 1
fi
echo "Built $out"
if [[ "$install_app" == true ]]; then
    swift -module-cache-path "$PWD/.build/SwiftCache" Scripts/Install.swift
fi
