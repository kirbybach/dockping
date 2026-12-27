#!/bin/bash
# Run from a clean checkout with a Developer ID Application identity and
# a notarytool keychain profile. This script never publishes a release.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${DOCKPING_NOTARY_PROFILE:?Set DOCKPING_NOTARY_PROFILE to a notarytool keychain profile}"
[[ -z "$(git status --porcelain)" ]] || { echo 'Commit or set aside local changes first.' >&2; exit 1; }
./test.sh
./test.sh --native
DOCKPING_SIGNING=distribution ./build.sh
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
cd build
out="DockPing-$version-$(uname -m).zip"
ditto -c -k --keepParent DockPing.app submit.zip
xcrun notarytool submit submit.zip --keychain-profile "$DOCKPING_NOTARY_PROFILE" --wait
xcrun stapler staple DockPing.app
xcrun stapler validate DockPing.app
codesign --verify --deep --strict DockPing.app
spctl --assess --type execute --verbose=2 DockPing.app
ditto -c -k --keepParent DockPing.app "$out"
shasum -a 256 "$out" > "$out.sha256"
dmg="${out%.zip}.dmg"
python3 ../Tools/installer.py DockPing.app "$dmg"
identity=$(security find-identity -v -p codesigning | awk -v requested="${DOCKPING_IDENTITY:-}" '
    index($0, "\"Developer ID Application:") && (requested == "" || $2 == requested) {print $2}
')
[[ "$identity" =~ ^[0-9a-fA-F]{40}$ ]] || { echo "Select a Developer ID Application identity." >&2; exit 2; }
codesign --force --timestamp --sign "$identity" "$dmg"
xcrun notarytool submit "$dmg" --keychain-profile "$DOCKPING_NOTARY_PROFILE" --wait
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
shasum -a 256 "$dmg" > "$dmg.sha256"
echo "Candidates in build/ are $out and $dmg. Verify a fresh download on another Mac before publishing."
