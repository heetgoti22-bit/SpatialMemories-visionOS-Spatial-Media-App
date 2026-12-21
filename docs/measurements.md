# Measurements

Every number in the README or on a resume must point to a row here. A blank cell means **not measured yet**.
Simulator timings do not count: the Simulator runs on the Mac and has no Neural Engine.

The app's Lab window (Settings > Open Lab) takes most of these and writes them to `measurements.csv`,
which you can export from the same window or find in the Files app.

| Date | Device, build | What | Before | After | How |
|---|---|---|---|---|---|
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

## Test coverage

Scope: line coverage of the `MemoryKit` package, without the app target. Run it with
`swift test --enable-code-coverage && ../Tools/coverage.sh` in `MemoryKit`.
