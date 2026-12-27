# DockPing releases

Official Mac downloads use Developer ID Application signing for team `5RJDNA94S8` and bundle identifier `com.kirbybach.DockPing`. Keep both stable across releases. A certificate renewal on the same team can preserve the signing requirement. An ad hoc build gets a different identity after recompilation and can invalidate an existing Accessibility grant.

The first signed release is 0.1.5 (6). It replaced the preview in the download links without changing the app version. Keep the preview URL immutable. Starting with the next release, increment both version fields in Info.plist before archiving.

## Sign in Xcode Organizer

1. Use a clean checkout on Apple silicon. Run `Tools/archive.sh` to test and create a versioned archive under build/. The intermediate product is for signing only.
2. Open the archive in Xcode Organizer. Choose **Distribute App → Custom → Direct Distribution → Upload**. Select the DockPing team, automatically manage signing and confirm the Developer ID Application certificate, version, build and architecture. Upload to Apple’s notary service.
3. When Organizer shows **Ready to distribute**, choose **Export Notarized App**. Save the app as DockPing.app in its own directory. Preserve its signature and ticket.
4. Run `Tools/release.sh --from-xcode /absolute/path/to/DockPing.app`. The packaging Mac needs Python 3 with ds-store and mac-alias. Use `DOCKPING_PREVIOUS_APP` with the absolute path of a previous official release to check signing requirements in both directions. Without that option the script checks against the original Developer ID requirement.
5. This path packages a signed, notarized app in a Finder disk image. The outer DMG has no separate notarization ticket. Only describe the app as notarized.

## Sign with a local Developer ID certificate

With a local signing identity and notarytool keychain profile, run `DOCKPING_NOTARY_PROFILE=profile Tools/release.sh`. Set `DOCKPING_IDENTITY` to a certificate fingerprint if more than one identity is available. This path also signs, notarizes and staples the disk image. Keep credentials and app binaries out of Git.

## Check and publish

- Test first launch, skipping or allowing Accessibility, disabled monitors, private titles and optional usage. Test approvals, questions, relaunch, Dock dragging, auto-hide, multiple displays, sleep and Reduce Motion. Record skipped checks. Test upgrading over the previous signed build with live sizing on. Confirm macOS keeps access and DockPing reports a live measurement.
- Stage the versioned DMG and SHA-256 file at the website root. Commit the matching checksum in site/. The **Verify Mac download** workflow downloads the image on a separate Mac, compares its checksum, mounts it read-only, checks the app’s architecture and Developer ID, validates the ticket and runs Gatekeeper. Check the results before promoting a download.
- Update the website, README and site/version.json to match the verified release. Preserve previous download URLs and the last good signed release for rollback. Remove a release from distribution if it exposes private titles or opens the wrong conversation.
- Keep `./build.sh` and `Tools/preview.sh` for local development. Never promote an ad hoc preview to the official download or update feed.
