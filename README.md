# SpatialMemories – visionOS Spatial Media App

[![CI](https://github.com/heetgoti22-bit/SpatialMemories-visionOS-Spatial-Media-App/actions/workflows/ci.yml/badge.svg)](https://github.com/heetgoti22-bit/SpatialMemories-visionOS-Spatial-Media-App/actions/workflows/ci.yml)
![Platform](https://img.shields.io/badge/platform-visionOS%202%2B-black)
![Swift](https://img.shields.io/badge/Swift-6%20toolchain-orange)
![Xcode](https://img.shields.io/badge/Xcode-26%2B-blue)

SpatialMemories is an Apple Vision Pro app that turns a photo library into events you can stand inside.
It groups photos and videos on the device, places them around you, plays 2D and spatial video,
gives flat photos depth, shows 3D scans, and pins memories to real walls and tables.

![An event opened in the space, with its photos in an arc](docs/images/arc.jpg)

_The pictures in these screenshots are generated test images in the visionOS simulator._

## Features

- **Automatic events.** Photos are grouped by time, place and visual similarity, with titles such as "Paris, May 30, 2026".
- **Three layouts.** An arc around you, a timeline on the wall, or a stack to flip through.
- **Depth for flat photos.** Depth Anything V2 Small runs on device through Core ML, and a Metal compute shader turns its output into a 3D surface.
- **2D and spatial video.** An event's first two videos are prepared in advance and up to three players stay ready, with scrubbing previews and playback controls.
- **3D scans.** Add a USDZ model to an event and it stands next to the photos. A command-line Object Capture tool makes the models.
- **Pinning.** Drop a memory near a wall or table to pin it there with an ARKit world anchor.
- **Accessibility.** VoiceOver labels and actions, and support for Reduce Motion.
- **Private by design.** No server, account or analytics.
- **Lab window.** Built-in measurements for indexing, video start time, depth, pins and rendering, plus a user-study screen.

| Library | Wall timeline | Stack |
|---|---|---|
| ![Event grid](docs/images/grid.jpg) | ![Wall timeline](docs/images/wall.jpg) | ![Stack](docs/images/stack.jpg) |

| Photo with depth | Video |
|---|---|
| ![A photo open in the space](docs/images/photo-depth.jpg) | ![A video playing with its controls](docs/images/video.jpg) |

## Status

| Area | State |
|---|---|
| Build | Builds with Xcode 26.6 for the device and the simulator |
| Tests | 68 MemoryKit tests pass on macOS, covering 99.5% of the package's lines |
| Simulator | Browsing, filters, layouts, depth, video and 3D objects have been run in the visionOS 26.5 simulator |
| Vision Pro | Not run yet. Pinning, hand tracking and spatial video need the headset |
| Performance and user study | Not measured yet, so no numbers are claimed |

The remaining work is listed in [docs/device-sessions.md](docs/device-sessions.md) and [docs/measurements.md](docs/measurements.md).

## Technology

| Area | Frameworks |
|---|---|
| Interface | SwiftUI, UIKit |
| Spatial | RealityKit, ARKit |
| Machine learning | Vision, Core ML |
| Graphics | Metal, LowLevelMesh |
| Media | PhotoKit, AVFoundation |
| Quality | XCTest, GitHub Actions |

The package uses the Swift 6 language mode. The app target uses Swift 5 mode with complete concurrency checking.

## Architecture

```mermaid
flowchart LR
    Photos[(Photo library)] --> Indexer[LibraryIndexer<br>Vision feature prints]
    Indexer --> Core[MemoryCore<br>clustering, cache, titles]
    Core --> Model[AppModel]
    Model --> Window[Window<br>event grid]
    Model --> Space[MemorySpaceController<br>immersive space]
    Layout[LayoutKit<br>arc, wall, stack, snapping] --> Space
    Depth[DepthService<br>Core ML] --> Mesh[ParallaxRenderer<br>Metal + LowLevelMesh] --> Space
    Playback[PlaybackKit<br>player pool, scrubber] --> Space
    ARKit[WorldService<br>planes, anchors, hands] --> Space
```

`MemoryKit` is a Swift package with three libraries that know nothing about RealityKit or PhotoKit,
so their tests run without a simulator.

| Library | What it does |
|---|---|
| MemoryCore | Models, event clustering, embedding cache, pins, depth maps, statistics |
| LayoutKit | The three layouts, wall and table snapping, the grid mesh |
| PlaybackKit | Preloaded player pool, scrubbing, start-time log |

To add a kind of memory, conform a type to `MemoryContent` and register it in `MemoryContentRegistry`.

### How events are made

1. Photos are split where there is a gap of more than 4 hours or a jump of more than 50 km.
2. Neighbouring groups that look alike are merged, using Vision feature prints. This joins a trip split by a night's sleep.
3. Groups of one or two photos are folded into a nearby event.

### Project layout

```
SpatialMemories/      The app: views, immersive space, depth, playback, Lab
MemoryKit/            Swift package with the tested logic
Tools/                Depth model converter, coverage script, Object Capture tool
docs/                 Headset checklist, measurements, user study, release steps
.github/workflows/    Tests and app build on every push
```

## Getting started

You need an Apple silicon Mac and Xcode 26 or later with the visionOS platform. Xcode also needs the
Metal Toolchain, a separate download: `xcodebuild -downloadComponent MetalToolchain`.

```sh
git clone https://github.com/heetgoti22-bit/SpatialMemories-visionOS-Spatial-Media-App.git
cd SpatialMemories-visionOS-Spatial-Media-App
open SpatialMemories.xcodeproj
```

Choose an Apple Vision Pro simulator and run the SpatialMemories scheme. To run on a headset, first choose
your team under Signing & Capabilities.

### Optional: depth

The Core ML model is not in Git because of its size. Without it the app works, and photos stay flat.

```sh
python3.12 -m venv .venv && source .venv/bin/activate
pip install -r Tools/requirements.txt
python Tools/convert_depth.py
```

### Optional: 3D scans

Turn about 40 photos of one object into a USDZ file, then add it with **Add 3D scan** next to an event.

```sh
cd Tools/PhotogrammetryCLI
swift run -c release PhotogrammetryCLI ./mug_photos ./mug.usdz
```

## Using the app

1. Allow access to your photos. They appear grouped by event.
2. Click **Videos** or **Spatial** to filter them.
3. Click **Open in space** to stand inside an event, or click one photo or video to open it directly.
4. Use the panel in front of you to change the layout, control a video or go back.
5. On a headset, drag a memory to a wall or table to pin it.
6. Click **Leave** to return to the window.

The simulator has no plane detection, hand tracking or Neural Engine. There, pinning is unavailable
and photos are grouped by time and place only.

## Tests

```sh
cd MemoryKit
swift test --enable-code-coverage && ../Tools/coverage.sh
```

## Privacy

Photos and videos never leave your devices. The one thing sent out is an event's coordinates, to Apple,
to look up its place name. Settings can turn that off. See [PRIVACY.md](PRIVACY.md).

## Credits

Depth estimation uses [Depth Anything V2 Small](https://huggingface.co/depth-anything/Depth-Anything-V2-Small-hf)
by Yang et al., under the Apache License 2.0.

## License

The code in this repository is released under the [MIT License](LICENSE).

The Depth Anything V2 Small model is not part of this repository and is not covered by it. The model has its own license, the Apache License 2.0, which applies when you download and convert it with `Tools/convert_depth.py`.
