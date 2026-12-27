# DockPing

See which Codex chat needs you, right beside your Mac Dock. Click the widget to return to a conversation, or Option-click to see recent activity. You review and answer requests in ChatGPT.

[Download for Mac](#download-for-mac) · [Try the interactive demo](https://dockping.kirbybach.me) · [Build from source](#build-from-source) · [Report a bug](https://github.com/kirbybach/dockping/issues/new?template=bug.md)

[![DockPing with a fictional task beside the Dock](site/social.jpg)](https://dockping.kirbybach.me)

## Download for Mac

[DockPing 0.1.12 for Apple silicon](https://dockping.kirbybach.me/DockPing-0.1.12-arm64.dmg) · [SHA-256 checksum](https://dockping.kirbybach.me/DockPing-0.1.12-arm64.dmg.sha256)

The app is signed with Developer ID and notarized by Apple. It requires macOS 14 or later and the ChatGPT desktop app with Codex. Open the DMG, drag DockPing onto Applications, eject the disk image, open DockPing from Applications and choose **Start DockPing**. Quit any earlier version before replacing it.

For precise spacing, choose **Enable Live Resizing** on the next screen. Turn on **DockPing** in macOS System Settings and approve the prompt. The setup screen detects access automatically. With ChatGPT open and the widget visible beside the bottom Dock, look for **Live Dock sizing active**. Choose **Skip for Now** to use estimated sizing instead. On new installs, DockPing checks for unanswered question IDs, visible prompt buttons and sidebar activity. Button and sidebar checks use the same Accessibility permission as live resizing. You can turn off each check during setup or in **Settings → Activity & privacy**. Updates preserve your saved choices.

**Upgrading?** Quit DockPing and replace the old app in the same Applications folder. Keep just one installed copy. If you used a preview, macOS may ask you to allow Accessibility again.

If live sizing needs permission again, open the bird menu and select **Settings → Widget → Open Accessibility Settings**. If DockPing is already allowed but the app still asks, remove the stale entry and add the installed copy. Later updates signed with the same identity should retain the permission.

To verify the disk image, run `shasum -a 256 DockPing-0.1.12-arm64.dmg` and compare the result with the published SHA-256 digest.

`563f9c66d4e175348f80fc1b59837b2824d5102a71f32599eeb17341a640fbff`

## Build from source

Bring an Apple silicon Mac, Xcode with the macOS 26 SDK or newer, and the ChatGPT desktop app with Codex. The deployment target is macOS 14. The development build was compiled and tested on macOS 27.2. Older releases, alternate Dock configurations and different desktop client versions need further testing. For the Developer ID signed app, use the download above.

```sh
git clone https://github.com/kirbybach/dockping.git
cd dockping
./test.sh
./build.sh
open build/DockPing.app
```

Select **Start DockPing**. A bird appears in your menu bar. Start a Codex conversation and look beside the bottom Dock. For regular use, quit DockPing and move the app from the build folder to Applications before enabling launch at login. The local build has an ad hoc signature. Rebuilding it may require you to renew optional Accessibility access. No package dependencies are required for a local build.

In 0.1.4 and later, choose **Check for Updates** from the bird menu or enable **Automatically Check for Updates**. Automatic checks are off by default. If enabled, DockPing checks the published version once a day and offers to open the download page when a newer build is available. You control installation. Older versions need a manual update.

## How it works

- **Click** to open the displayed chat. The widget follows the same order as the list. Approvals come first, then reply requests, then active chats. The most recently updated chat wins within each group. Opening a chat leaves its requests pending until you respond. When DockPing cannot verify the destination it opens the desktop app. It never chooses a conversation by title.
- **Option-click** for the list. Requests come first. The menu bar counts identified requests even when the Dock hides. A single orange question mark indicates an unconfirmed request. If a source goes offline, the menu shows the loss of coverage and the widget clears any request it can no longer detect.
- **Right-click** for settings. Pick a side, turn on requests-only mode or disable the bounce. Only new requests bounce while visible. Reduce Motion disables the bounce. A side Dock or a crowded screen can leave only the menu bar available.
- **Next Request** opens the highest-priority waiting conversation. The optional shortcut is Control + Option + Command + Return. If it is taken, use the menu.
- **Activity Sources** shows separate connection checks for the ChatGPT catalog and local Codex. **Recent** means the chat was updated without an explicit running or completion signal. The desktop app can delay or omit updates. Use Pause Monitoring to stop reading. Clear finished only dismisses results for this session.

## Privacy and limits

The onboarding preview uses fictional data. Once enabled, the reader checks recent activity while the desktop app is running. It reads the desktop ChatGPT catalog and local Codex state and history databases in read-only mode. The catalog reader uses conversation IDs, status, timestamps and optional chat names. It never queries messages or account IDs. The two readers work independently, so a missing history database does not hide catalog activity. Starting with 0.1.7, new installs show chat titles by default. Select **Hide chat titles** before starting or under **Settings → Activity & privacy** to keep names hidden. Upgrades keep your saved choice. This profile can include conversations from other signed-in accounts. Titles and snapshots stay in memory. DockPing persists preferences, has no telemetry and never sends chats to a DockPing server.

| Optional check | What it does |
| --- | --- |
| Structured questions | SQLite checks recent turn items for question IDs without a matching reply. The app gets pending IDs, not message text. |
| Visible prompt buttons | Uses Accessibility to detect approval or reply button pairs and explicit stop-generation controls in ChatGPT. A running chat with no verified link appears as ChatGPT. DockPing never clicks these buttons. |
| Sidebar checks | Uses Accessibility to read visible status labels. When prompt checks are also on, a visible stop-generation button can identify work in a uniquely selected, linked sidebar chat in that window. Selection alone never indicates work. The widget rechecks stale activity when it appears. Hidden, translated or unlabeled rows can be missed. |
| Live resizing | Uses Accessibility to measure the Dock. Basic placement works without this permission. |
| Update checks (0.1.4+) | Requests a small version file from dockping.kirbybach.me over HTTPS. No chat information or account identifiers are sent. The host receives standard network information such as your IP address. |
| Codex usage | Asks the running app’s signed-in Codex client for account limits and token totals. This can contact the account service. The ring shows the lowest remaining percentage. Turn this off to stop reads and clear the display. |

This is an independent utility by [Kirby Bach](https://kirbybach.me). OpenAI and Apple do not sponsor or endorse it. Desktop schemas and UI labels can change. Keep native notifications enabled. Missing data is not evidence that a task finished. If status stops working, check Activity Sources and the installed app version. CLI-only sessions and ordinary questions in message text are outside the current scope.

## Test, update or remove

Run `./test.sh` for isolated ChatGPT catalog, SQLite, privacy, alert, link, usage and placement fixtures. Run `./test.sh --native` in a graphical Mac session for widget rendering, clicks and VoiceOver actions. The optional synthetic sidebar test reports a skip if the test process lacks Accessibility. These tests do not require your account.

For an optional live check, set `DOCKPING_CHECK_ID` to the conversation UUID and run `./test.sh --live-catalog`. It checks local metadata with titles hidden for up to 90 seconds. It succeeds only when that chat is the active headline and the widget action targets its verified chat URL. It never opens the chat or prints its ID.

To update, quit the app and replace it with a fresh download or rebuild it from the latest source. To remove it, turn off Launch at Login, quit, move DockPing.app to the Trash and remove any grant under System Settings → Privacy & Security → Accessibility. To erase preferences, run `defaults delete com.kirbybach.DockPing` while the app is closed. Conversations stay in ChatGPT.

See [release checks](RELEASE.md), [security reporting](SECURITY.md) and the [MIT license](LICENSE). The license covers the code and original materials. Product names and app icons shown in contextual previews belong to their respective owners.
