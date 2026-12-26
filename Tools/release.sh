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
echo "Candidate: build/$out. Verify a fresh download on another Mac before publishing."
