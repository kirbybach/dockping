# Release checks

1. On a clean checkout, build and run both test modes in the README. Record the OS, desktop build and any skipped checks. Confirm the introduction works with all monitors disabled.
2. Try concurrent chats, a question, an approval, interruption, completion and relaunch. Check hidden titles, stale and unavailable status, disabled usage and loss of Accessibility access. Test a bottom Dock with and without auto-hide, multiple screens, a side Dock, small screens, Reduce Motion and sleep. Check CPU and memory at idle and during resizing.
3. Test new installations with 3 to 5 volunteers. Collect feedback about installation, missed requests, correct navigation and whether they kept the app enabled. Use only synthetic examples in issues. An agent cannot answer for the user. Keep native alerts on.
4. For a binary release, increment the version and build in Info.plist. Use a clean checkout and set DOCKPING_NOTARY_PROFILE to a notarytool keychain profile. Optionally set DOCKPING_IDENTITY to choose the fingerprint of one valid Developer ID Application identity. Run Tools/release.sh on the release Mac. It signs with hardened runtime, submits to Apple for notarization and validates the ticket before archiving.
5. Verify the ZIP checksum, signature, stapled ticket and Gatekeeper assessment from a clean download on another Mac. Only then attach the ZIP and checksum to the matching GitHub release and change the website CTA. Keep credentials and build artifacts out of Git.
6. Keep the previous verified build available. If a release exposes titles or opens the wrong conversation, remove the affected download, document the issue, and revert the site to the prior release or source-only instructions.

The landing page is static. Serve site/index.html and site/social.jpg together at the domain root.
