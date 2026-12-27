#!/bin/bash
# Official DockPing downloads must retain the same macOS privacy identity.
set -euo pipefail
cd "$(dirname "$0")/.."
app=${1:?Usage: Tools/verify-release.sh path/to/DockPing.app [previous/DockPing.app]}
team=5RJDNA94S8
bundle=com.kirbybach.DockPing
info="$app/Contents/Info.plist"
fail() { echo "$*" >&2; exit 1; }
for key in CFBundleShortVersionString CFBundleVersion CFBundleIdentifier; do
    [[ $(plutil -extract "$key" raw "$info") == "$(plutil -extract "$key" raw Info.plist)" ]] ||
        fail "Exported $key does not match the checkout."
done
[[ $(plutil -extract CFBundleIdentifier raw "$info") == "$bundle" ]] || fail "Unexpected app identifier."
lipo "$app/Contents/MacOS/DockPing" -verify_arch arm64

# Pin the team and Developer ID application class, never the leaf certificate
# fingerprint. Normal certificate renewals should not break the upgrade path.
requirement="anchor apple generic and identifier \"$bundle\" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"$team\""
designated() {
    codesign -d -r- "$1" 2>&1 | sed -n 's/^designated => //p'
}
current=$(designated "$app")
[[ -n "$current" && "$current" != *cdhash* ]] || fail 'A stable signing identity is required. Ad hoc builds are local only.'
codesign --verify --deep --strict --all-architectures -R="$requirement" "$app"
metadata=$(codesign -dvvv "$app" 2>&1)
grep -q '^Timestamp=' <<< "$metadata" || fail 'Missing secure timestamp.'
grep -Eq '^CodeDirectory .*\(.*runtime.*\)' <<< "$metadata" || fail 'Missing hardened runtime.'

# The first public Developer ID build sets the baseline. With a previous
# release, require mutual compatibility in both directions as in Apple TN3127.
if [[ -n "${2:-}" ]]; then
    previous=$(designated "$2")
    [[ -n "$previous" ]] || fail 'Missing previous signing requirement.'
    codesign --verify --strict --all-architectures -R="$requirement" "$2"
    codesign --verify --strict --all-architectures -R="$previous" "$app"
    codesign --verify --strict --all-architectures -R="$current" "$2"
else
    # Reject unreviewed custom requirements, even from the same team.
    baseline='anchor apple generic and identifier "com.kirbybach.DockPing" and (certificate leaf[field.1.2.840.113635.100.6.1.9] /* exists */ or certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ and certificate leaf[subject.OU] = "5RJDNA94S8")'
    [[ "$current" == "$baseline" ]] || fail 'Signing requirement changed. Compare against the previous signed app.'
fi
echo "Verified DockPing Developer ID ($team) and upgrade identity."
