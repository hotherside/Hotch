# Changelog

Notable user-facing changes are recorded here.

## 2.8.0

- **See your Gemini limits.** Sign in to the Antigravity CLI with `agy login`, then turn on Gemini in Settings → Providers. Check your five-hour and weekly usage, reset times and recent history. This requires a Google account that reports plan limits through `agy usage`.
- **Follow Antigravity sessions.** Open Gemini to see recent chats alongside your plan. Hotch estimates working and idle status from local activity.
- **Keep more plans in view.** With three or more providers, the compact card gives each one a row. Choose Gemini under Show on the tab to add its dial to the screen edge or Dock.

Thanks to Oliver Kriska (@oliver-kriska) for contributing Gemini usage and Antigravity sessions for macOS and Linux in [Hotch #10](https://github.com/hotherside/Hotch/pull/10).

## 2.7.8

- **Quieter background checks.** When the card is closed and Codex is quiet, Hotch checks the thread list less often. Opening the card or new session activity brings back the usual refresh rate.
- **Less work when you open the card.** Home keeps CPU, memory and temperature readings live. Hotch waits until you visit the Mac tab to load detailed charts and check disk capacity.
- **Fewer repeat reads.** Hotch reuses session details from unchanged Claude and Codex files. Timers and approval reminders keep updating.

## 2.7.7

- **Steadier dragging.** Move the tab along either edge or beside the Dock without the jump on pickup or release. A quick drag uses the position where you let go. The dials wait for you to move again before magnifying.
- **Less work at rest.** The tab responds to pointer movement and reuses its display geometry. Hotch waits until you need a card or alert to create its window.
- **Smaller reads for Codex usage.** Hotch looks for the newest reading in small blocks, stopping when it finds one.

## 2.7.6

- **A smoother sweep across the dials.** The dial under your pointer grows towards the desktop. The next two dials grow progressively less, all from the same baseline. The tab keeps its depth against the bezel or beside the Dock.
- **See which dial you’re reading.** A small label follows the active dial. Hover as long as you like and click to open the full card.
- **More control over scale.** In Settings → Where Hotch lives, Size sets the resting dials from 80% to 160%. Magnification now runs from Off to 3× and defaults to 2.5×. Your slider position carries over, so the previous maximum now gives you 3×. Reduce Motion keeps the dials still.

## 2.7.5

- **Dials lift off the edge.** Hover over a dial on either side of the screen or beside the Dock. Its number moves inside the arc as the dial grows, and the tab stays still. Click the dial to open the card.
- **Match a reading by colour.** Each plan, CPU and memory icon shares its progress arc’s colour. If a reading is unavailable, the icon stays muted and the dial shows a dash.
- **Keep your settings.** Size, Magnification and the choice of Used or Remaining carry over. Reduce Motion keeps the dials still.

## 2.7.4

- **Hover to read, click to open.** The edge tab and Dock bar wait for a click, however long you hover. Move away from the card or click outside to close it. You can also click the tab again or press Escape.
- **Set the resting size.** In Settings → Where Hotch lives, drag Size from 80% to 160%. The original size is 100%.
- **Stronger, smoother magnification.** Dials grow towards the desktop and make room for their neighbours. The standard setting is now 1.6×, with a maximum of 1.8×. Your slider position carries over, including Off. Reduce Motion keeps the dials still.

## 2.7.3

- **Read the dials before the card opens.** Pause on one dial for 0.8 seconds to open the card. Moving to a different dial restarts the wait. A click opens and pins the card immediately.
- **Adjust Magnification and Card delay** in Settings → Where Hotch lives. Choose how much each dial grows on the Detailed tab or beside the Dock. Set the delay from 0.2 to 1.5 seconds, or choose Click only to browse indefinitely.
- **Your magnification preference carries over.** The tab stays fixed against the bezel. Reduce Motion keeps the dials still.

## 2.7.2

- **Magnify individual dials.** Move the pointer along the Detailed tab or the bar beside the Dock. Each reading grows as you approach it and settles back when you move into the card.
- **Fixed a jump and gap at the screen edge.** The tab stays flush with the bezel throughout the animation. The card and click area stay in place.
- **Your hover preference carries over.** The setting is now called **Magnify dials on hover** in Settings → Where Hotch lives. Reduce Motion keeps the dials still.

## 2.7.1

- **One setting for plan usage, CPU and RAM.** Choose Used or Remaining in Settings → Display → Meters show. Remaining shows idle CPU and the memory left after subtracting Memory Used, including reclaimable cache. The numbers, dials and charts follow your choice. Memory pressure still comes from macOS.
- **Enlarge the tab on hover** in Settings → Where Hotch lives. The Detailed side tab can widen toward the card while staying flush with the screen edge. It stays fixed by default. Minimal, the Dock and Reduce Motion keep their original size.

## 2.7.0

- **Choose White, Black or Liquid Glass** in Settings → Where Hotch lives → Appearance. Black meets the bezel with a pure black edge, even on hover. The tab, its card and its alerts share the same finish.
- **Open dials on the edge and by the Dock.** A small dot marks each percentage. The curves soften as you hover, while the numbers stay in place. Reduce Motion keeps the shape still.
- **See where your plan stands.** Open Claude or Codex in the card to see each window’s usage and reset time. Estimates appear separately from the measured reading.
- **Look back 90 minutes.** Select a plan window to see how much you used in five-minute intervals. Gaps in the readings stay blank, and a reset doesn’t count as new usage.

## 2.6.1

- **One step to the card.** Hover over the side tab to open the card. Click to keep it open. The tab stays in place throughout.
- **Slimmer edges.** The side tab has shorter curves and less padding around the same rings and text. Four readings now fit in 40 × 216 points.
- **Detailed** replaces Compact automatically and keeps your selected readings. **Minimal** stays a thin handle even when the card opens. The bar by the Dock is unchanged.

## 2.6.0

- **Compact** is the new default for the left and right edges. The first two selected readings stay visible in monochrome. A running Focus clock can take the last visible slot.
- **Hover for readings, click for the card.** Rest on the tab for a moment to see the full set of rings. Click to open, then click again, click outside or press Escape to dismiss. A session waiting for input leaves an amber mark.
- In **Settings → Where Hotch lives**, choose **Minimal** for a slim handle or **Detailed** for the previous always-visible rings and hover-to-open behaviour. The bottom bar keeps its existing controls.
- The side tab and floating card use native Liquid Glass on macOS 26 and later, with a material fallback on older versions and an opaque surface for Reduce Transparency.
- Home groups Mac readings in one row. Click any reading for details. Clipboard previews on Home and Desk stay hidden until you choose **Show clipboard**.
- An available update appears beside Settings in the footer.
- Experimental Linux builds bring the four-tab layout to GNOME.

## 2.5.0

- macOS: four tabs instead of six, shown as symbols beside the page's name. **Hotch** is home: usage, CPU, memory and thermals, a one-click Focus start and the last two clipboard items. **AI** puts each provider's plan windows above the sessions running on it. **Mac** is unchanged. **Desk** holds Focus, the clipboard and Backpack mode.
- macOS: a Claude Code session shows the step it is on and how long that step has run, and a session waiting on you shows the command it wants approved. Codex sessions keep their project line.
- macOS: an alert on the screen-edge tab is now a label beside the tab instead of a bar growing out of it, and the sessions ring turns amber while a session waits on you.
- macOS: the screen-edge tab is one control. Hovering tints the whole tab and opens the card; a click keeps it open, also when it opened on hover, and a second click closes it without the hover reopening it. Its readouts no longer highlight or switch pages one by one, since the card's tabs do that.
- macOS: the edge tab shows a usage ring for each AI provider, so Claude and Codex both appear, and Settings → Where Hotch lives chooses its readouts: Claude, Codex, Sessions, Memory and CPU, one slot each, and whether a running Focus timer takes the last slot.
- macOS: switching tabs swaps the page in one frame while the card's height eases to fit. The page no longer blanks or cross-fades, the card no longer drops off its anchor when it grows, and clicking tabs quickly can no longer cut off the bottom of the card.
- macOS: an available update is a green button at the bottom left of every tab.
- macOS: Backpack mode lives on the Desk tab; the footer shows it only while it is on.
- macOS: amber and clay status words are darker in light mode, so small text clears 4.5:1 contrast.

## 2.4.0

- macOS: Hotch now keeps itself up to date with Sparkle. Once a day it checks for a new version and shows the release notes with Install, Remind Me Later and Skip This Version. Check for Updates… is in Settings → App updates and the Hotch menu.
- macOS: if you have Hotch 2.2.0 or 2.3.0, download this version from the release page once, as those versions cannot update themselves. Later versions arrive in the app.
- macOS: an update window never appears over the welcome or during a Focus run. A line in the card says an update is available and brings the window back.
- macOS: Download and install updates automatically is an opt-in in Settings. It waits until the card is closed and no Focus timer or Backpack session is running, or until you quit.
- macOS: a Focus timer running when an update installs carries on in the new version.
- macOS: the update check sends only the Hotch and Sparkle versions to hotch.hotherside.com and can be turned off. Sparkle's anonymous system profile is off. Sparkle is Hotch's first third-party package.
- Linux: the GNOME top-bar button is back. 2.3.0 left it out of the panel, so the default top-bar home showed nothing and the card opened at the screen's left edge. Fixed by Simon (@sire6).
- Linux: say when a newer Linux release is out, checking GitHub at most once a day and on demand (`hotch update-check`). A quiet line in the GNOME card footer and a tray menu item link to the release page, with **Skip this version**; Hotch never downloads or installs updates. Turn it off in Settings or with `hotch settings set updateChecks false`. Releases that change only macOS no longer attach Linux packages, so Linux users hear only about releases that change Linux.
- Linux: **Check now** in Settings says when it could not check (offline, rate-limited, or no package for this machine). `hotch settings set updateSkipped` accepts `v2.4.0` as well as `2.4.0`.

## 2.3.0

- The macOS app is unchanged from 2.2.0 apart from its version number; this release adds Linux.
- Add experimental Linux support, contributed by Simon (@sire6): a GNOME companion, a tray on other desktops, and a Rust CLI for Claude/Codex usage, sessions, CPU, memory and battery.
- Add Linux Settings with top bar, pill, orb and three screen-edge placements, system/light/dark appearance, used/remaining display, provider controls and refresh intervals.
- Add a persistent GNOME Focus timer/stopwatch and an optional five-entry clipboard history held only in memory, with supplied password-manager privacy markers skipped.
- Show failed Linux provider refreshes with the original reading age and a two-hour expiry; use Codex thread status and discover older resumed rollouts.
- Publish version-checked amd64/arm64 Debian packages, a standalone GNOME extension ZIP and Linux checksums with each release. Linux remains experimental and has not been validated on a desktop by the maintainer; see its support matrix and desktop validation checklist.

## 2.2.0

- Keep all six navigation targets in a taller, gentler screen-edge rail, with smaller live readouts, deliberate hover switching and stable card attachment.
- Introduce the Quiet companion home view: attention first, clearer AI capacity and freshness, and a concise Mac summary.
- Replace the notch icon with a companion curve and warm signal; improve text, keyboard focus and system accessibility support.
- Restore Notch placement alongside screen edges, floating companions and the menu bar, including displays without a camera cutout.
- Simplify Focus into Timer and Stopwatch modes, make duration choices explicit and keep the clock visible on the active companion.
- Add labelled Backpack entry points on Now, in footers and in the menu; opening them explains setup before starting a session.
- Harden local API-key storage permissions and add filesystem security checks.
- Greet new users with a short welcome letter and one setup screen for placement, provider detection and clipboard history, then point to where Hotch now lives. A copy opened from the disk image is told so in the letter instead of an alert. Clipboard history starts off on fresh installs and preserves existing choices on upgrades.
- Stop macOS asking for access to the Desktop or Documents folder over the welcome when Hotch is opened from a terminal in a project there, as `make run` does. The Claude Code usage read no longer looks in that folder.
- Confirm session host handoffs before dismissing the panel; explain unavailable or ambiguous destinations.
- Prepare the project for public contribution with build guidance, privacy and security notes, and CI checks.
- Refresh provider setup, session, system-monitoring, and clipboard documentation to match the current app.

## 2.1.4

- Current pre-open-source source baseline. See the repository history for earlier development changes.
