# Hotch 2.7.7 validation

Tested on 20 December 2026 on Apple silicon with a 2560 × 1440 point desktop at 2×, a 55 point Dock strip and Reduce Motion off. The release source is [7e3912d](https://github.com/hotherside/Hotch/commit/7e3912d12c2ac4a5e5ef05e9bbb36289a2a9ac4b).

## Reproduction and regression coverage

The 2.7.6 controller was driven with a scripted pointer on a four-dial right tab at 110% size and 2× magnification. The rendered tab disappeared on pickup. On release the tab briefly drew 160 points in from the right edge. Inspecting the final window frame alone missed both faults.

- `make check` passed. The geometry checks include negative display origins, different Dock heights, corner hysteresis and placement round trips at all resting sizes. Synthetic log tests cover long UTF-8 records, empty lines, a missing final newline, partial records and an exact byte boundary.
- `make check-rail-interaction` passed. The signed update archive passed 179 assertions with 1,172 sampled frames. Local AppKit events exercise the SwiftUI drag gesture on the right, left and bottom. Other cases sample the drawn pixels through pickup and release, including a raised dial, a final position beyond the last movement, drops away from the edge, size changes during placement, pinned cards, Minimal, and reloads of saved settings.
- `make check-card-motion` passed 523 checks, including hover, click, card departure, alerts, finishes, magnification, clipping and notch transitions. A separate development change releases the test runner’s AppKit bitmaps after each sample. The rerun passed with 226 MiB peak RSS. Use the current checkout for this developer test.
- Apple accepted the universal app and disk image. The public DMG and ZIP matched the local binaries byte for byte. The app extracted from the public ZIP passed Gatekeeper and strict code-signing checks. Its executable matched the installed copy.

These tests use isolated, invisible windows and synthetic pointer input. They do not establish physical multi-monitor, Intel hardware, or independent user acceptance. For a manual pass, drag from an end dial along the bezel, diagonally onto the Dock strip and back. Release both near and away from an edge. Check that there is no blank frame, the tab stays put after release, the next hover magnifies normally, and a click opens the card. Repeat on a second display with another scale factor and after unplugging and reconnecting it.

## Resource observations

For the installed app, the same settings and approximately 45-second warm idle windows gave the following process measurements. CPU is a percentage of one core. The footprint column is the range of samples taken at five-second intervals. Provider refreshes and other system activity can vary.

| Mac build | CPU | Interrupt wakeups | Physical footprint |
| --- | ---: | ---: | ---: |
| 2.7.6 | 0.88% | 2,002 | 47.6–52.2 MiB |
| 2.7.7 | 0.77% | 242 | 45.8–45.9 MiB |

A second 90-second idle window on 2.7.7 averaged 0.71% of one core and ended at 44.3 MiB. The motion benchmark is separate from the installed app. Run `make benchmark-rail` without pixel capture. A five-second simulated sweep went from about 20% of one core to about 12%. The quiet rail made 5 pointer reads in 5 seconds, down from 200. Across three batches of ten card opens and closes the final build unmounted the card every time. Peak RSS after each batch was 81.2, 81.9 and 82.5 MiB. Temporary graphics allocations took the test process to 134 MiB of physical footprint during hover. It returned to around 40 MiB after the sweep.

In a separate optimised Swift harness, ten lookups near the end of a synthetic 8 MiB file peaked at 19.4 MiB physical footprint with the previous array reader and 2.2 MiB with the backward block reader. The gain depends on where the newest usable record lies. This figure applies to the isolated reader.
