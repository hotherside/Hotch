# Marketing assets

Everything for the README, the website and social posts, in one place. All of it shows the real app on demo data; session names and figures are fictional. Sources and render steps are in [Showcase/README.md](../../Showcase/README.md).

## Video

Filmed from the real app's own windows with `Hotch --render-tour` (see [Showcase/README.md](../../Showcase/README.md)): no screen recording, and the windows are never on screen.

| File | What it is |
|---|---|
| `video/hotch-tour.mp4` | The full tour: a dark take, then a light one; 37.8 s, 1520 x 1200, 30 fps, silent |
| `video/hotch-tour.gif` | The README cut: the dark take; 18.9 s, 960 px, 15 fps |
| `video/hotch-placements.gif` | Browse magnified dials and pause to open the card in Black on the right edge, White on the left and Liquid Glass beside an illustrative Dock. Recorded with `--render-placements` on demo data |

## Screenshots and brand

Native renders of the real views, composed by `tools/compose-media.swift` where several share a frame.

| File | What it shows |
|---|---|
| `screenshots/four-tabs-light.jpg`, `-dark.jpg` | The card's four tabs side by side |
| `screenshots/homes-light.jpg`, `-dark.jpg` | The edge tab, the Dock bar, the pill and the orb where each lives |
| `screenshots/native-tour.gif` | Each tab, the Update button and an alert beside the tab |
| `screenshots/focus-setup.png` | The Desk tab before a Focus run: Timer and Stopwatch |
| `screenshots/notch-focus.png` | Focus running in the Notch view |
| `screenshots/overview-dark.png` | The Hotch tab's card beside the edge tab |
| `brand/app-icon.png` | The app icon, 512 x 512 |

## Stills and social (2.4 design)

These were cropped from the 2.4 reel's footage and still show its six-section rail and card. Re-render them with the HyperFrames pipeline before using them again.

| File | What it shows |
|---|---|
| `stills/hotch-hero.jpg` | Headline beside the open AI card |
| `stills/hotch-split.jpg` | Light and dark, split across one live card |
| `stills/hotch-notch.jpg` | The original notch view |
| `stills/hotch-alert.jpg` | An alert growing out of the tab, light appearance |
| `social/hotch-social-preview.png` | GitHub social preview, 1280 x 640 (Settings > Social preview) |
| `social/hotch-social-2x.jpg` | The same card at 2560 x 1280 for other networks |

In the 2.4 stills the desktop around Hotch is drawn: generated wallpapers, a stand-in menu bar, terminal and Dock, and no Apple hardware, with titles set in Inter (SIL Open Font License). The current media use a plain backdrop and no type.
