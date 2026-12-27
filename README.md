# DockPing

See which Codex chat needs you, right beside your Mac Dock. Click the widget to return to a conversation, or Option-click to see recent activity. You review and answer requests in ChatGPT.

[Download for Mac](#download-for-mac) · [Try the interactive demo](https://dockping.kirbybach.me) · [Build from source](#build-from-source) · [Report a bug](https://github.com/kirbybach/dockping/issues/new?template=bug.md)

[![DockPing with a fictional task beside the Dock](site/social.jpg)](https://dockping.kirbybach.me)

## Download for Mac

[DockPing 0.1.5 for Apple silicon](https://dockping.kirbybach.me/DockPing-0.1.5-preview-arm64.dmg) · [SHA-256 checksum](https://dockping.kirbybach.me/DockPing-0.1.5-preview-arm64.dmg.sha256)

This preview requires macOS 14 or later and the ChatGPT desktop app with Codex. Open the DMG, drag DockPing onto Applications, eject the disk image, open DockPing from Applications and choose **Start DockPing**. Quit any earlier version before replacing it.

For precise spacing, choose **Enable Live Resizing** on the next screen. Turn on **DockPing** in macOS System Settings and approve the prompt. The setup screen detects access automatically. With ChatGPT open and the widget visible beside the bottom Dock, look for **Live Dock sizing active**. Choose **Skip for Now** to use estimated sizing instead. Other chat checks stay off.

The preview uses an ad hoc signature. Apple has not notarized it, so macOS may block the first launch. See [Apple’s guidance](https://support.apple.com/en-us/102445) and only open apps you trust. To check this specific archive, compare the result of `shasum -a 256 DockPing-0.1.5-preview-arm64.dmg` with the following value.

`8033b8e7121dfaa8f842e70039db960f90da16476ed0e667a33917c258c37c5b`

Already set up? Open the bird menu and choose **Settings → Widget → Follow live Dock resizing**. Select **Open Accessibility Settings** if prompted. If an older preview is already allowed but access is missing, remove its entry and add the current DockPing app from Applications. You can adjust the gap and width in Widget settings.

Earlier downloads include [0.1.4](https://dockping.kirbybach.me/DockPing-0.1.4-preview-arm64.dmg) and [0.1.3](https://dockping.kirbybach.me/DockPing-0.1.3-preview-arm64.dmg).

## Build from source

Bring an Apple silicon Mac, Xcode with the macOS 26 SDK or newer, and the ChatGPT desktop app with Codex. The deployment target is macOS 14. The development build was compiled and tested on macOS 27.2. Older releases, alternate Dock configurations and different desktop client versions need further testing. This release has no notarized installer.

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

- **Click** the widget to return to the displayed chat. When DockPing cannot verify the destination it opens the desktop app. It never chooses a conversation by title.
- **Option-click** for the list. Requests come first. The menu bar counts identified requests even when the Dock hides. A question mark indicates an unconfirmed hint.
- **Right-click** for settings. Pick a side, turn on requests-only mode or disable the bounce. Only new requests bounce while visible. Reduce Motion disables the bounce. A side Dock or a crowded screen can leave only the menu bar available.
- **Next Request** cycles through waiting conversations. The optional shortcut is Control + Option + Command + Return. If it is taken, use the menu.
- **Activity Sources** shows what is available. Use Pause Monitoring to stop reading. Clear finished only dismisses results for this session.

## Privacy and limits

The onboarding preview uses fictional data. Once enabled, the reader checks recent activity while the desktop app is running. It reads local Codex metadata from the default Mac profile’s state and history databases in read-only mode. It uses turn status, identifiers and times. Turning off Hide chat titles also reads names. This profile can include conversations from other signed-in accounts. Titles and snapshots stay in memory. DockPing persists preferences, has no telemetry and never sends chats to a DockPing server.

| Optional check | What it does |
| --- | --- |
| Structured questions | SQLite checks recent turn items for question IDs without a matching reply. The app gets pending IDs, not message text. |
| Visible prompt and sidebar checks | Use macOS Accessibility to inspect prompt controls and visible sidebar activity. Hidden, translated or unlabeled rows can be missed. |
| Live resizing | Uses Accessibility to measure the Dock. Basic placement works without this permission. |
| Update checks (0.1.4+) | Requests a small version file from dockping.kirbybach.me over HTTPS. No chat information or account identifiers are sent. The host receives standard network information such as your IP address. |
| Codex usage | Asks the running app’s signed-in Codex client for account limits and token totals. This can contact the account service. The ring shows the lowest remaining percentage. Turn this off to stop reads and clear the display. |

This is an independent utility by [Kirby Bach](https://kirbybach.me). OpenAI and Apple do not sponsor or endorse it. Desktop schemas and UI labels can change. Keep native notifications enabled. Missing data is not evidence that a task finished. If status stops working, check Activity Sources and the installed app version. CLI-only sessions and ordinary questions in message text are outside the current scope.

## Test, update or remove

Run `./test.sh` for isolated SQLite, privacy, alert, link, usage and placement fixtures. Run `./test.sh --native` in a graphical Mac session for widget rendering, clicks and VoiceOver actions. The optional synthetic sidebar test reports a skip if the test process lacks Accessibility. The tests do not require your account.

To update, quit the app and replace it with a fresh download or rebuild it from the latest source. To remove it, turn off Launch at Login, quit, move DockPing.app to the Trash and remove any grant under System Settings → Privacy & Security → Accessibility. To erase preferences, run `defaults delete com.kirbybach.DockPing` while the app is closed. Conversations stay in ChatGPT.

See [release checks](RELEASE.md), [security reporting](SECURITY.md) and the [MIT license](LICENSE). The license covers the code and original materials. Product names and app icons shown in contextual previews belong to their respective owners.
