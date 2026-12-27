#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
cache="$PWD/.build-cache"
mkdir -p "$cache/Modules" "$cache/DockPing.iconset" build
stage=$(mktemp -d "$cache/stage.XXXXXX")
trap 'rm -rf "$stage"' EXIT
bundle="$stage/DockPing.app"
mkdir -p "$bundle/Contents/"{MacOS,Resources}
options=(-swift-version 5 -module-cache-path "$cache/Modules" -target "$(uname -m)-apple-macos14.0")
if [[ ! -s "$cache/DockPing.icns" || Sources/PingMark.swift -nt "$cache/DockPing.icns" || Tools/Icon.swift -nt "$cache/DockPing.icns" ]]; then
    xcrun swiftc "${options[@]}" Tools/Icon.swift Sources/PingMark.swift -o "$cache/Icon"
    "$cache/Icon" "$cache/DockPing.iconset"
fi
cp "$cache/DockPing.icns" "$bundle/Contents/Resources/"
cp Info.plist "$bundle/Contents/"
plutil -lint "$bundle/Contents/Info.plist"
xcrun swiftc "${options[@]}" -O -whole-module-optimization Sources/*.swift -o "$bundle/Contents/MacOS/DockPing"
case "${DOCKPING_SIGNING:-adhoc}" in
    adhoc) codesign --force --sign - --identifier com.kirbybach.DockPing "$bundle" ;;
    development|distribution)
        prefix="Apple Development:"
        stamp=--timestamp=none
        if [[ "$DOCKPING_SIGNING" == distribution ]]; then
            prefix="Developer ID Application:"
            stamp=--timestamp
        fi
        identity=$(security find-identity -v -p codesigning | awk -v prefix="$prefix" -v requested="${DOCKPING_IDENTITY:-}" '
            index($0, "\"" prefix) && (requested == "" || $2 == requested) { print $2 }
        ')
        if [[ ! "$identity" =~ ^[0-9a-fA-F]{40}$ ]]; then
            echo "Select one valid $prefix identity using DOCKPING_IDENTITY." >&2
            exit 2
        fi
        codesign --force --sign "$identity" "$stamp" --options runtime --identifier com.kirbybach.DockPing "$bundle" ;;
    *) echo "Unknown signing mode" >&2; exit 2 ;;
esac
codesign --verify --strict "$bundle"
if [[ -e build/DockPing.app ]]; then mv build/DockPing.app "$stage/previous.app"; fi
mv "$bundle" build/
echo "Built build/DockPing.app"
