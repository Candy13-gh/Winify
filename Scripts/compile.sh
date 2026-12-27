#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
flags=(-parse-as-library -swift-version 5 -target "$(uname -m)-apple-macos13.0" -module-cache-path "$PWD/.build/SwiftCache")
sources=(Sources/Winify/*/*.swift Sources/Winify/Modules/*/*.swift)
case "${1:-release}" in
    release)
        swiftc "${flags[@]}" -O -whole-module-optimization "${sources[@]}" -o .build/Winify
        swiftc "${flags[@]}" -O -application-extension -module-name WinifyFinder \
            Sources/WinifyFinder/*.swift Sources/Winify/Modules/Finder/{NewFileRules,CutSession,GrantChannel,FileIdentity,FinderSound,PasteContent}.swift \
            -Xlinker -e -Xlinker _NSExtensionMain -o .build/WinifyFinder ;;
    test) swiftc "${flags[@]}" -D WINIFY_TEST "${sources[@]}" Sources/WinifyFinder/*.swift Tests/WinifyTests/*.swift -o .build/WinifyTests ;;
    *) exit 2 ;;
esac
