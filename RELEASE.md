# Release checks

## Installer artwork and layout

Only the packaging Mac needs Python 3 with ds-store and mac-alias. The installer uses a native Swift renderer, a Finder icon layout and a standard Applications link. To package an already signed and stapled app exported from Xcode Organizer, run `python3 Tools/installer.py /path/to/DockPing.app build/DockPing-VERSION-arm64.dmg`. Verify the app on the mounted volume with `codesign --verify --deep --strict /Volumes/DockPing/DockPing.app` and `xcrun stapler validate /Volumes/DockPing/DockPing.app`. Check the artwork, drag targets and launch on a second Mac. An app ticket only covers the app. Check the disk image separately before describing the image as notarized.

## Ad hoc preview

For an explicitly unnotarized preview, increment both version fields and commit the app sources. Run `Tools/preview.sh` on Apple silicon. It archives tracked app files, runs both test modes, builds in isolation and verifies the extracted app and creates a DMG. Keep the DMG, ZIP and their SHA-256 files outside Git. Serve the DMG and checksum at the website root with their versioned filenames. Match the digest in the README, keep the first-launch warning next to the download, and verify the downloaded bytes. A local signature check does not establish publisher identity or Gatekeeper acceptance.

## Developer ID release

1. On a clean checkout, build and run both test modes in the README. Record the OS, desktop build and any skipped checks. Confirm the introduction works with all monitors disabled.
2. Try concurrent chats, a question, an approval, interruption, completion and relaunch. Check hidden titles, stale and unavailable status, disabled usage and loss of Accessibility access. Test a bottom Dock with and without auto-hide, multiple screens, a side Dock, small screens, Reduce Motion and sleep. Check CPU and memory at idle and during resizing.
3. Test new installations with 3 to 5 volunteers. Collect feedback about installation, missed requests, correct navigation and whether they kept the app enabled. Use only synthetic examples in issues. An agent cannot answer for the user. Keep native alerts on.
4. For a binary release, increment the version and build in Info.plist. Use a clean checkout and set DOCKPING_NOTARY_PROFILE to a notarytool keychain profile. Optionally set DOCKPING_IDENTITY to choose the fingerprint of one valid Developer ID Application identity. Run Tools/release.sh on the release Mac. It signs with hardened runtime, submits to Apple for notarization and validates the ticket before archiving. It then signs, notarizes and staples the DMG.
5. Verify the DMG and ZIP checksums, signature, stapled ticket and Gatekeeper assessment from a clean download on another Mac. Only then attach the DMG, ZIP and checksums to the matching GitHub release and change the website CTA. Keep credentials and build artifacts out of Git.
6. Keep the previous verified build available. If a release exposes titles or opens the wrong conversation, remove the affected download, document the issue, and revert the site to the prior release or source-only instructions.

Keep site/version.json at the version and numeric build of the current public download. Update it when publishing a verified release. The landing page is static. Serve all files in site/ at the domain root alongside the current download and checksum.
