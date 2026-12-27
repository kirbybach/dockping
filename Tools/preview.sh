#!/bin/bash
# Create the explicitly ad hoc preview from tracked sources. For Developer ID
# distribution, use Tools/release.sh instead.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $(uname -m) == arm64 ]] || { echo "Requires an Apple silicon Mac" >&2; exit 1; }
git diff --quiet HEAD -- Info.plist build.sh test.sh Sources Tests Tools/Icon.swift Tools/Installer.swift Tools/installer.py || {
    echo 'Commit changes to app sources before packaging.' >&2; exit 1
}
mkdir -p build
dest="$PWD/build"
tmp=$(mktemp -d "$dest/preview.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
git archive HEAD Info.plist build.sh test.sh Sources Tests Tools/Icon.swift Tools/Installer.swift Tools/installer.py | tar -x -C "$tmp"
cd "$tmp"
./test.sh
./test.sh --native
DOCKPING_SIGNING=adhoc ./build.sh
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
out="DockPing-$version-preview-arm64.zip"
cd build
ditto -c -k --norsrc --noextattr --keepParent DockPing.app "$out"
ditto -x -k "$out" verify
codesign --verify --deep --strict --verbose=2 verify/DockPing.app
cmp DockPing.app/Contents/MacOS/DockPing verify/DockPing.app/Contents/MacOS/DockPing
lipo verify/DockPing.app/Contents/MacOS/DockPing -verify_arch arm64
shasum -a 256 "$out" | tee "$out.sha256"
dmg="${out%.zip}.dmg"
python3 ../Tools/installer.py verify/DockPing.app "$dmg"
shasum -a 256 "$dmg" | tee "$dmg.sha256"
mv "$out" "$out.sha256" "$dmg" "$dmg.sha256" "$dest/"
