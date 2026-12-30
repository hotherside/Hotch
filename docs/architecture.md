# Architecture

Hotch is a Swift Package that builds a menu-bar macOS app and a small helper executable. It uses SwiftUI for presentation and Apple frameworks for app lifecycle, process/system readings, and helper registration. Its one third-party package is Sparkle, for in-app updates.

## Main areas

- `Sources/Hotch/` contains the app, settings, floating/edge/menu-bar surfaces, and local system sampling.
- `Sources/Hotch/Providers/` contains usage and balance sources, local session readers, credential storage, and provider state.
- `Sources/BackpackShared/` defines the XPC contract shared by the app and helper.
- `Sources/HotchBackpackHelper/` contains the privileged helper used by Backpack mode.
- `Support/` contains the launch-daemon property list embedded in the app bundle.
- `Sources/Hotch/AppUpdater.swift` wraps Sparkle: when a scheduled update window may appear, when a downloaded update may relaunch the app, and the card's update line.
- `Makefile` builds the app bundle, embeds and signs Sparkle, packages disk images and update archives, and provides maintainer release and validation targets.

## Data flow and boundaries

The app reads provider credentials or local client status from the current user's machine. Claude usage is requested from Claude Code's local interface; Codex usage and thread metadata are read through the installed Codex app-server and local session files; Gemini usage and Antigravity session summaries are requested from the local Antigravity CLI (`agy usage --json` and `agy conversations list`, with stat-only `.db` / `.db-wal` modification times for recency). Grok, Kimi, and DeepSeek use vendor account APIs when configured. These paths provide account usage or billing data; they do not submit prompts for inference. Session files can contain conversation content, so parsers should extract only the fields the UI needs and must not transmit transcript text.

The edge, floating and menu bar cards use `CompactCard`. Home and the edge tab show each provider's most consumed window. Selecting a provider on Home or a window on AI opens the provider detail. Selecting another window switches the chart while preserving the return destination. Reselecting AI shows all providers.

The Detailed tab and Dock bar use a resting scale of 80–160%, stored in `HotchPrefs.dialSize`. At 100% the side tab is 40 points wide. Magnification has eight levels above Off and defaults to 2.5× with a maximum of 3×. Older choices keep their slider position, including Off. The previous delay setting is ignored. Minimal keeps its narrow handle. All three placements open on click and close on departure, outside click, a second click or Escape. The keyboard shortcut and explicit navigation can still hold the card open.

`RailController` reserves a transparent margin in its fixed window for the largest wave. The resting slots and card anchor come from the visible tab at its chosen size, independently of the reserved canvas. Hit testing follows the individual raised faces and lets neighbouring apps receive clicks in unused space. A display link follows the pointer while the lens moves, then stops. `RailLens` uses elapsed time for easing and a cosine falloff that reaches zero three slots from the pointer. `RailSurface` extends lengthwise and keeps the same depth. The dials share a constant inset from the bezel. `RailWave.cursor` maps the pointer into the enlarged row by inverting the projected centres, including the constrained positions near a corner. Crossing a gap keeps the lens active while a click there goes to the window underneath. `RailWave` shares each dial’s centre and scale between rendering and hit testing. As the dial rises, the value moves inside its arc and a circular backing keeps both legible off the edge. Plan, CPU and memory icons use their arc colour when a reading is available. The lens settles as the card opens. Reduce Motion keeps the resting size. Run `--render-placements <directory>` to review both sides and the Dock with demo data.

The same canvas travels with the tab during a drag. `RailPlacement` preserves the grip and clamps the visible shape before deriving the transparent window. Mouse-up uses the last pointer position. Only the distance back to the edge is animated. Changes to size or placement during travel are reconciled once it ends.

The edge tab uses local and global mouse movement events. With a closed card a one-second timer reconciles missed events and changes of Space. While the display link runs, only that link samples the pointer. The fast leave check is active while the card is open, or as a fallback if AppKit cannot install both movement observers. The shared card and edge alert create their windows on demand.

Run `make check` for geometry and data tests. In a logged-in Mac session run `make check-rail-interaction` to check dragging with local AppKit events and sampled pixels, `make check-card-motion` for hover and card transitions, and `make benchmark-rail` separately for resource measurements. Both window checks use synthetic data. The benchmark includes 30 open and close cycles and reports process CPU as a share of one core and peak RSS so far. Peak RSS is a high-water mark, so measure the live physical footprint separately when checking memory recovery.

`UsageDisplayMode` converts busy CPU and Memory Used for display only. Remaining uses idle CPU and total memory minus Memory Used, so reclaimable cache is included. Stored samples, per-process figures and memory pressure retain their original meaning.

`HotchPrefs.railFinish` defaults to Liquid Glass. White and Black set the appearance on the edge panel, its alert and the card opened from it. A solid fill bypasses glass, edge strokes and hover tint. Opening the shared card from another anchor restores the system appearance. The tab style, placement and readouts are independent.

The usage bars show the current reading in the selected direction. Forecasts use `WindowReading` and appear separately. The 90-minute chart uses only the existing local `UsageHistoryStore`. Each five-minute bar counts increases observed at sample time in percentage points. A drop greater than four points or a gap longer than ten minutes starts a new baseline. Small downward corrections must recover before they count as new usage. Missing samples leave a gap, while an observed zero draws a short line. Stale readings keep their age and hide forecasts and activity.

System readings are sampled locally. Advanced sensor readings use undocumented Apple interfaces, so changes to those readers need care and real hardware review. Backpack mode crosses a privilege boundary: the app must be properly signed for the helper, the user approves the helper through macOS, and app/helper communication uses XPC. Keep helper behavior narrow and fail safely so normal sleep is restored if the app disappears.

System sampling follows visible demand. Ordinary cards keep their live readings and histories, while process enumeration runs only for the Mac overview and CPU/memory details. Capabilities combine across clients so closing one view cannot disable another view's readings. Process CPU uses 100% for one logical core; whole-Mac CPU averages across all logical cores. Window sizing coalesces intrinsic-size callbacks and avoids repeating resize/shadow work when the measured size is unchanged.

Clipboard history is in-memory, text-only, and optional. Preserve its size limit, lifetime, disable behavior, and concealed/transient marker checks when changing it.

Updates come from Sparkle and its appcast, the app's only request that is not to a provider. Each update is an EdDSA-signed zip of the notarised app, checked against the public key in `Info.plist` and the Developer ID before it replaces the bundle in place, which keeps the Backpack helper's registration path. Hotch is not sandboxed, so Sparkle's XPC services are stripped from the bundle. Anonymous system profiling is off. `UpdatePolicy` keeps scheduled windows off the welcome and Focus runs and holds automatic installs for a quiet moment; an update relaunch hands a running Focus timer to the new version. The `Appcast` workflow publishes `docs/appcast.xml`, alone, to GitHub Pages at `hotch.hotherside.com` once every download it names exists.

## Checks

`make check` is the repository's combined build and local validation entry point; `--check-updates` covers the update timing rules without a feed. `make helper-selftest` runs the helper's scripted state-machine check without issuing real power-management commands. CI can compile and run scripted checks, but physical Mac sensor behavior, signing prompts, and lid-close sleep behavior require manual validation on supported hardware.

The plan usage checks run under `make check`. Run `make check-card-motion` in a logged-in Mac session to test the window transitions. To inspect native views with fictional readings, run `.build/release/Hotch --snapshot-parts build/parts --snapshot-dark --display-mode remaining`. The output includes Home, AI and the Claude and Codex details.

## Experimental Linux port

`linux/` is an independent Rust executable, with a GNOME Shell frontend in `linux/gnome-extension/`. It shares no runtime code with the macOS SwiftUI views. The binary reads local vendor CLIs and session metadata, and exposes stable JSON for the frontend or scripts; its tray uses the same providers and settings.

`settings.rs` and the GNOME model validate preferences in `~/.config/hotch/gnome.json` (or `XDG_CONFIG_HOME`). The extension watches that file for CLI edits. Provider toggles gate both usage child processes and session scanning. Usage errors retain an explicitly stale reading for at most two hours. Codex thread status takes precedence over the local rollout fallback.

GNOME owns placement, appearance, Focus and clipboard state. Focus stores only the current run with wall-clock timing. Clipboard contents stay in memory, are disabled by default, skip supplied sensitive MIME markers, and are cleared on disable. Every signal, process and main-loop source is cleaned up when the extension stops. Tests cover pure state, CLI fixtures and the extension lifecycle with GNOME API doubles; desktop rendering and Wayland behavior still require Linux validation.

Linux checks build Debian packages and an extension ZIP. The separate release workflow builds amd64/arm64 assets from an existing release tag, checks all macOS/Linux versions, and uploads Linux checksums. See the Linux README for feature gaps and the desktop validation checklist.
