#!/bin/bash
# Package a cloud-signed Organizer export, or use a local Developer ID with notarytool.
# No ad hoc fallback. No automatic publishing.
set -euo pipefail
if [[ "${1:-}" == --from-xcode && $# == 2 ]]; then
    mode=cloud
    app=$(cd "$2" && pwd -P)
elif [[ $# == 0 ]]; then
    mode=local
    : "${DOCKPING_NOTARY_PROFILE:?Set a notarytool keychain profile or use --from-xcode /path/to/DockPing.app}"
else
    echo "Usage: Tools/release.sh [--from-xcode /path/to/DockPing.app]" >&2
    exit 2
fi
cd "$(dirname "$0")/.."
[[ -z "$(git status --porcelain)" ]] || { echo 'Commit or set aside local changes first.' >&2; exit 1; }
[[ $(uname -m) == arm64 ]] || { echo 'Use an Apple silicon release Mac.' >&2; exit 1; }
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
mkdir -p build
tmp=$(mktemp -d "$PWD/build/release.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
if [[ "$mode" == local ]]; then
    ./test.sh
    ./test.sh --native
    DOCKPING_SIGNING=distribution ./build.sh
    app="$PWD/build/DockPing.app"
    Tools/verify-release.sh "$app" "${DOCKPING_PREVIOUS_APP:-}"
    ditto -c -k --keepParent "$app" "$tmp/submit.zip"
    xcrun notarytool submit "$tmp/submit.zip" --keychain-profile "$DOCKPING_NOTARY_PROFILE" --wait
    xcrun stapler staple "$app"
fi
Tools/verify-release.sh "$app" "${DOCKPING_PREVIOUS_APP:-}"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=2 "$app"
out="DockPing-$version-arm64.zip"
dmg="${out%.zip}.dmg"
ditto -c -k --keepParent "$app" "$tmp/$out"
ditto -x -k "$tmp/$out" "$tmp/extracted"
Tools/verify-release.sh "$tmp/extracted/DockPing.app" "${DOCKPING_PREVIOUS_APP:-}"
xcrun stapler validate "$tmp/extracted/DockPing.app"
python3 Tools/installer.py "$app" "$tmp/$dmg"
if [[ "$mode" == local ]]; then
    identity=$(security find-identity -v -p codesigning | awk -v requested="${DOCKPING_IDENTITY:-}" '
        index($0, "\"Developer ID Application:") && index($0, "(5RJDNA94S8)") && (requested == "" || $2 == requested) {print $2}
    ')
    [[ "$identity" =~ ^[0-9a-fA-F]{40}$ ]] || { echo "Select a Developer ID Application identity." >&2; exit 2; }
    codesign --force --timestamp --sign "$identity" "$tmp/$dmg"
    xcrun notarytool submit "$tmp/$dmg" --keychain-profile "$DOCKPING_NOTARY_PROFILE" --wait
    xcrun stapler staple "$tmp/$dmg"
    xcrun stapler validate "$tmp/$dmg"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$tmp/$dmg"
else
    echo "Xcode signed and notarized the app. The outer disk image has no separate ticket."
fi
(cd "$tmp" && for file in "$out" "$dmg"; do shasum -a 256 "$file" > "$file.sha256"; done)
mv "$tmp/$out" "$tmp/$out.sha256" "$tmp/$dmg" "$tmp/$dmg.sha256" build/
echo "Release candidates in build/ are $out and $dmg."
