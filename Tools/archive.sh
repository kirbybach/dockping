#!/bin/bash
# Create an intermediate archive for Xcode cloud signing. Never ship its unsigned product.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $(uname -m) == arm64 ]] || { echo "Use an Apple silicon Mac." >&2; exit 1; }
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
build=$(plutil -extract CFBundleVersion raw Info.plist)
archive="$PWD/build/DockPing-$version-$build.xcarchive"
[[ ! -e "$archive" ]] || { echo "Archive already exists: $archive" >&2; exit 1; }
./test.sh
./test.sh --native
DOCKPING_SIGNING=adhoc ./build.sh
tmp=$(mktemp -d "$PWD/build/archive.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
app="$tmp/Products/Applications/DockPing.app"
mkdir -p "$tmp/Products/Applications"
ditto build/DockPing.app "$app"
python3 - "$tmp" <<'PY'
import datetime, pathlib, plistlib, subprocess, sys
archive = pathlib.Path(sys.argv[1])
info = archive / "Products/Applications/DockPing.app/Contents/Info.plist"
app = plistlib.loads(info.read_bytes())
def output(*cmd):
    return subprocess.check_output(cmd, text=True).strip()
version, build = output("xcodebuild", "-version").splitlines()
major, minor, patch = (version.split()[1].split(".") + ["0", "0"])[:3]
sdk = output("xcrun", "--sdk", "macosx", "--show-sdk-version")
app.update(CFBundleSupportedPlatforms=["MacOSX"], DTPlatformName="macosx",
           DTPlatformVersion=sdk, DTSDKName="macosx"+sdk,
           DTSDKBuild=output("xcrun", "--sdk", "macosx", "--show-sdk-build-version"),
           DTXcode=f"{int(major):02d}{minor}{patch}", DTXcodeBuild=build.split()[-1])
info.write_bytes(plistlib.dumps(app))
props = {k: app[k] for k in ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion")}
props.update(ApplicationPath="Applications/DockPing.app", Architectures=["arm64"],
             SigningIdentity="-", Team="5RJDNA94S8",
             IconPaths=["Applications/DockPing.app/Contents/Resources/DockPing.icns"])
metadata = dict(ArchiveVersion=2, CreationDate=datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None),
                Name="DockPing", SchemeName="DockPing", ApplicationProperties=props)
(archive / "Info.plist").write_bytes(plistlib.dumps(metadata))
PY
codesign --force --sign - --options runtime --identifier com.kirbybach.DockPing "$app"
codesign --verify --deep --strict "$app"
mv "$tmp" "$archive"
echo "Open $archive in Xcode Organizer for Developer ID signing and notarization."
