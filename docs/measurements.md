# Measurements

Every number in the README or on a resume must point to a row here. A blank cell means **not measured yet**.
Simulator timings do not count: the Simulator runs on the Mac and has no Neural Engine.

The app's Lab window (Settings > Open Lab) takes most of these and writes them to `measurements.csv`,
which you can export from the same window or find in the Files app.

| Date | Device, build | What | Before | After | How |
|---|---|---|---|---|---|
| | | Lining up real photos, by eye, 20 places | | | Stand there again, count the places with a visible break |
| | | Library size (photos, videos) | n/a | | Lab > Library |
| | | First indexing run | n/a | | Lab > Library |
| | | Launch with a full cache | n/a | | Lab > Library |
| | | Clustering precision, 20 events | n/a | | Lab > Check event grouping |
| | | Video start, median of 20 taps | | | Lab > Video start time, same 10 videos, twice each |
| | | Depth inference, median of 50 photos | n/a | | Lab > Depth model, after 5 warm-ups |
| | | Object Capture: photos, time, file size | n/a | | Printed by `PhotogrammetryCLI`; add the Mac model |
| | | Pins restored after a relaunch, of 10 | n/a | | Lab > Pins, and check positions by eye |
| | | Grid scrolling, SwiftUI against UIKit | | | Instruments, full library top to bottom |
| | | Frame rate, 100 cards and 1 video | | | Instruments, RealityKit Trace, 60 s |
| | | App memory, 100 cards and 1 video | | | Xcode memory gauge at 60 s; relaunch between runs |
| | | Battery drop, 15 minutes of playback | | | Same video and brightness, before and after |

"-45% memory" means (before - after) / before, taken from the memory row.

## Lining up photos

Measured on 2026-12-25 with `swift run -c release DemoScene evaluate` in `Tools/DemoScene`. The numbers are repeatable.

| What | By compass alone | Lined up |
|---|---|---|
| Error between overlapping photos, median of 441 pairs | 7.73° | 0.51° |
| Error between overlapping photos, 90th percentile | 19.82° | 1.43° |
| Error of the compass direction itself, median | 6.70° | 4.02° |

260 of 302 photos (86%) ended up within 1.5° of their true place among the others. 8 photos matched no other photo.

**The data is generated.** 24 landscapes from a shader, 8 to 18 photos each, with 13, 24 and 48 mm lenses. The photographer
moves about 0.4 m between photos, and exposure varies by about 0.3 stops. The sensor errors are assumptions: 8° for
each compass reading, 5° shared by a whole place, and 0.5° of tilt. Real photos have moving people, close objects and other errors,
so these numbers say that the method works, not how well it does on a real library. An error shared by all photos
cannot be seen in them, which is why the compass direction itself improves less.

## Test coverage

Scope: line coverage of the `MemoryKit` package, without the app target. Run it with
`swift test --enable-code-coverage && ../Tools/coverage.sh` in `MemoryKit`.
