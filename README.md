# Hotch

Hotch is a native macOS companion for a glance at AI plan usage, Claude Code, Codex and Antigravity sessions, and Mac activity. Keep it on a screen edge, by the Dock, around the notch, floating on your desktop, or in the menu bar. It is built with Swift and SwiftUI, targets macOS 14 or later, and its one third-party package is [Sparkle](https://sparkle-project.org), which keeps the Mac app up to date.

[![A pointer opens Hotch on the right edge, checks Claude usage history and visits the AI, Mac and Desk tabs before an alert appears](docs/marketing/video/hotch-tour.gif)](docs/marketing/video/hotch-tour.mp4)

The real app on demo data, filmed from its own windows. [Watch the full tour](docs/marketing/video/hotch-tour.mp4), in dark and then light. [See both screen edges and the Dock](docs/marketing/video/hotch-placements.gif).

**Try it:** [Download for macOS](https://github.com/hotherside/Hotch/releases/latest) · [Build from source](#build-from-source) · [Report a bug](https://github.com/hotherside/Hotch/issues/new/choose) · [Contribute](CONTRIBUTING.md)

Reach **@hotherside** on [Instagram](https://www.instagram.com/hotherside/) or [Threads](https://www.threads.com/@hotherside), or email [hello@hotherside.com](mailto:hello@hotherside.com).

> **Project status:** Hotch is an independent project and is not affiliated with Apple, Anthropic, OpenAI, Google, xAI, Moonshot AI, or DeepSeek. Provider data and availability depend on vendor accounts and interfaces, which can change.

## New in 2.8.0 · Gemini and Antigravity

Hotch can now show Gemini plan usage and Antigravity sessions on macOS and experimental Linux. Thanks to Oliver Kriska ([@oliver-kriska](https://github.com/oliver-kriska)) for [contributing support for both platforms](https://github.com/hotherside/Hotch/pull/10).

1. [Install Antigravity CLI](https://antigravity.google/docs/install/?tab=cli) and run `agy login` with your Google account. Check that `agy usage --json` reports your plan. [Google’s quota guide](https://antigravity.google/docs/cli/commands/usage/) explains which accounts show limits. Gemini API keys do not provide this reading.
2. Turn on **Gemini** in **Settings → Providers**. On the Mac, choose **Gemini** under **Show on the tab** if you want its dial on the edge or beside the Dock.
3. Open **Gemini** to see the five-hour and weekly limits, reset times and recent Antigravity sessions. An open chat with recent changes appears as working. After 90 seconds without changes it appears as idle. Hotch estimates this from activity and cannot tell whether a tool is waiting for approval.

On the Mac, the compact card now gives each plan a row when you have three or more providers enabled. Click a row to see its usage and sessions.

## Reading the dials

Hover over any dial on either screen edge or beside the Dock. The dial grows towards the desktop, its number slips inside the arc and a small label names the reading. The next two dials grow progressively less. The tab makes room along the edge and stays flush against the bezel. Plan, CPU and memory icons match their progress arcs. A muted icon with a dash means the reading is unavailable.

Hover for as long as you like. **Click the tab to open the card.** Move into the card to keep reading. Move away, click outside, click the tab again or press Escape to close it.

In **Settings → Where Hotch lives → Screen edge**, choose **Detailed** on either side or place Hotch beside the Dock.

- **Size** adjusts the resting dials and labels from 80% to 160%. The original size is 100%.
- **Magnification** ranges from Off to 3×. The default is 2.5×. At maximum, a centred dial reaches three times its usual diameter, the next reaches 2.5× and the one beyond reaches 1.5×. On short screens Hotch limits the spread to keep the row visible. Drag the slider to preview the effect on the tab. Reduce Motion keeps the dials still.

Choose **Used** or **Remaining** once in **Settings → Display → Meters show**. It applies to plan usage, CPU and RAM. With Remaining, 24% CPU use shows as 76% idle, and 59% memory use shows as 41% left. Memory left includes reclaimable cache. Pressure warnings still follow macOS.

With three or more providers, the AI tab shows plan limits and reset times in compact rows. Open Claude, Codex or Gemini to compare plan windows, see when each resets and check an estimate against your actual usage. Select a window for the last 90 minutes in five-minute intervals. Missing readings leave a gap in the chart.

Use **⌥⌘H** to keep the card open while your pointer is elsewhere. The shortcut can be switched off in Settings.

In **Settings → Where Hotch lives**, choose **Screen edge**. Under **Appearance**, select **White**, **Black** or **Liquid Glass**. The tab, its card and its alerts share the finish on either side or by the Dock. Black stays pure black all the way to the bezel, including on hover.

Under **Tab style** on a left or right edge, choose how much to show.

- **Detailed** shows your selected readings in a slimmer tab. A running Focus clock can take the last slot. This is the default, including for anyone who used Compact.
- **Minimal** keeps a narrow handle in place. It turns amber when a session needs your input.

Liquid Glass follows your Mac’s appearance. It uses native glass on macOS 26 and later, a frosted surface on older systems and an opaque background with Reduce Transparency. The images below use a flat rendering of the material and demo readings.

**Hotch** groups the Mac's three readings in a single row. **AI** shows your usage and sessions. **Mac** holds the detailed charts. **Desk** brings together Focus, clipboard history and Backpack mode. Choose **Show clipboard** on Home or Desk to reveal stored text.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/marketing/screenshots/four-tabs-dark.jpg">
  <img src="docs/marketing/screenshots/four-tabs-light.jpg" alt="The card's four tabs side by side: Hotch with usage, This Mac and Desk; AI with Claude and Codex plan windows above their sessions; Mac with every reading and the temperatures; Desk with a running Focus timer and the clipboard">
</picture>

## Features

- Usage windows for Claude, Codex, and Gemini, plus optional balance or usage sources for Grok, Kimi, and DeepSeek.
- Live Claude Code, Codex, and Antigravity session summaries, nested under each provider's usage. Select a session to bring its app forward when Hotch can identify the host. Antigravity rows are read-only. Claude Code sessions also show the step they are on, or the command waiting for your approval. A shortcut opens the app and may leave another thread selected.
- CPU, memory, network, disk, battery, process, and optional hardware sensor readings.
- A Focus timer or stopwatch with explicit controls and a persistent clock on your selected companion.
- Discoverable Backpack mode for keeping agents awake with the lid closed, with one-time helper approval and automatic limits.
- Optional in-memory clipboard history and brief alerts.
- Six homes: a tab on the left, right or bottom edge with the readouts you choose (Claude, Codex, Gemini, Sessions, Memory and CPU, and a running Focus clock); the original Notch view; a floating pill or orb; or the menu bar only.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/marketing/screenshots/homes-dark.jpg">
  <img src="docs/marketing/screenshots/homes-light.jpg" alt="Where Hotch can live: the edge tab flush on the right of the screen, the bar beside the Dock along the bottom, and the floating pill and orb on the desktop">
</picture>

<img src="docs/marketing/brand/app-icon.png" width="96" alt="Hotch app icon: a companion curve and warm signal">

<details>
<summary>Tour the four tabs</summary>

![Native view tour with demo data: the Hotch, AI, Mac and Desk tabs, the Update button in the footer, and an alert beside the edge tab](docs/marketing/screenshots/native-tour.gif)

Native view snapshots with demo data, one per tab, then the Update button and an alert.

</details>

<details>
<summary>Focus and the original Notch view</summary>

<img src="docs/marketing/screenshots/focus-setup.png" width="412" alt="The Desk tab before a run: Timer and Stopwatch, a task name, explicit duration choices and Start timer, above the clipboard and Backpack mode">

![Focus running in the Notch view, with the clock above the four tabs and the clipboard below](docs/marketing/screenshots/notch-focus.png)

</details>

## Install

Download `Hotch-2.8.0.dmg` from the [latest release](https://github.com/hotherside/Hotch/releases/latest), open it and drag **Hotch** into **Applications**. Then open Hotch from your Applications folder. It runs on macOS 14 Sonoma or later, on Apple silicon and Intel Macs.

Hotch is signed with a Developer ID and notarised by Apple, so it opens like any other app. A short welcome helps you choose where it lives, then points to it.

From 2.4.0, Hotch updates itself. Once a day it checks for a new version and shows what changed, with Install, Remind Me Later and Skip This Version. While an update is waiting, the card's footer carries an Update button. To have updates download and install on their own instead, or to stop checking, use **Settings → App updates**; automatic installs wait until the card is closed and no Focus timer or Backpack session is running. Hotch 2.3.0 and earlier cannot update themselves: download the latest version once more and later ones arrive in the app.

To check your download, compare `shasum -a 256 ~/Downloads/Hotch-2.8.0.dmg` with the SHA-256 shown next to the file on the release page.

Prefer to build it yourself? See [Build from source](#build-from-source).

## Build from source

### Experimental Linux support

Linux has a separate Rust backend and GNOME Shell frontend. It now includes Settings, top-bar/pill/orb/screen-edge placements, light/dark appearance, Focus, and optional in-memory clipboard history on GNOME 48–50. Other Linux desktops use a simpler tray with shared preferences through `hotch settings`. It supports Claude, Codex, and Gemini (via Antigravity CLI); macOS-specific integration and additional providers remain unavailable. See the [Linux installation guide and feature matrix](linux/README.md) for the supported combinations and current limitations.

Download the [experimental Linux packages and GNOME extension for 2.8.0](https://github.com/hotherside/Hotch/releases/tag/v2.8.0). The extension requires the matching Hotch binary.

### macOS

You need a Mac with Swift 6 and the macOS 26 SDK or newer to compile the optional Liquid Glass code. The resulting app runs on macOS 14 or later. Xcode 26.3 is the CI toolchain; matching Command Line Tools can also work. The Makefile prefers a locally installed 26.x SDK to avoid missing SwiftUI macro plugins in some newer CLT installations.

```sh
git clone https://github.com/hotherside/Hotch.git
cd Hotch
make app
```

The app bundle is created at `build/Hotch.app`. `make run` builds it and launches it. `make check` runs the project's build and local validation checks. `make app-universal` builds Apple Silicon and Intel slices and requires a toolchain that can cross-compile both architectures.

## Connect providers

On first launch, a short welcome letter introduces Hotch. One setup screen then helps you choose placement, detects configured providers, and offers optional clipboard history, and Hotch points to where it now lives when you finish. You can replay the welcome from Settings. Open Settings from the Hotch menu bar item or card to configure providers. Claude reads plan usage through Claude Code, which must be installed and signed in. Codex reads usage and thread metadata through the Codex app-server; the Codex app/CLI and a signed-in account are needed. Gemini reads plan usage through the Antigravity CLI (`agy`), which must be installed and signed in. Grok, Kimi, and DeepSeek are optional and require the corresponding vendor API key; Grok also needs a team ID. Provider credentials are sent to their respective vendor to request usage or balance data. These requests do not run model inference.

Data sources and setup details can change with vendor software and account plans. Check the provider's status in Settings if a row cannot connect.

## Privacy and data handling

Hotch is local-first: its settings, usage history, and session summaries are stored on your Mac. To provide live readings, it makes account or billing requests to the configured provider, and launches the installed Claude Code, Codex or Antigravity client where required. Those vendors receive the requests they need to answer. Hotch does not submit prompts for model inference. On macOS it also asks `hotch.hotherside.com` once a day whether a newer Hotch exists; that request names only the Hotch and Sparkle versions, and you can turn it off in Settings → App updates. An update itself is downloaded from GitHub only when you choose Install or turn on automatic installs. See [Software updates](SHARING.md#software-updates-macos).

The experimental Linux port also asks GitHub's public releases API once a day whether a newer Linux release exists, sending only its version in the User-Agent. It never downloads or installs anything. Turn the check off in its Settings or with `hotch settings set updateChecks false`.

Hotch reads local Claude Code and Codex session metadata to show titles, status and context usage. Those logs may contain conversation content. Hotch parses them locally and does not upload transcripts. Antigravity titles come from [the CLI conversation list](https://antigravity.google/docs/cli/conversations/) and can include a preview of your first prompt. Hotch checks file modification times for recency without opening Antigravity databases. Provider requests and the vendor clients remain subject to their own privacy policies.

Optional clipboard history stores up to five recent text items in memory only, truncates long text, and skips pasteboard writes marked concealed, transient, or autogenerated. Quitting or disabling the feature clears its in-memory list. Review [Privacy and data handling](SHARING.md) for more detail.

Provider API keys you add are stored as plaintext files restricted to your macOS user, not embedded in the app. Software running as that same user can read them. Apple signing and notarization credentials are maintainer-only build credentials and are not shipped. See the [publication security review](docs/security-review.md) for the scope and findings of the initial audit.

Backpack mode installs a privileged helper only after the user approves it in System Settings. It temporarily changes sleep behavior while active and has battery, thermal, time, and agent-completion guardrails. Optional temperature, fan, and power readings use undocumented Apple sensor interfaces and can vary across Mac models and macOS releases.

## Contribute

See [CONTRIBUTING.md](CONTRIBUTING.md) for setup, checks, and small ways to help. Please read [SECURITY.md](SECURITY.md) before reporting a vulnerability. The project is distributed under the MIT License; see [LICENSE](LICENSE) and [third-party notices](THIRD_PARTY_NOTICES.md).

If Hotch is useful to you, consider starring the repository. Bug reports, documentation improvements, and focused pull requests are welcome.

## Releases

Mac downloads on the [Releases page](https://github.com/hotherside/Hotch/releases) are signed with the maintainer's Developer ID and notarised by Apple. See [RELEASING.md](RELEASING.md) for the release steps. Builds you make from source are not notarised, and Backpack mode only works in the signed download.
