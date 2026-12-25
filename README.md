# SpatialMemories – visionOS Spatial Media App

[![CI](https://github.com/heetgoti22-bit/SpatialMemories-visionOS-Spatial-Media-App/actions/workflows/ci.yml/badge.svg)](https://github.com/heetgoti22-bit/SpatialMemories-visionOS-Spatial-Media-App/actions/workflows/ci.yml)
![Platform](https://img.shields.io/badge/platform-visionOS%202%2B-black)
![Swift](https://img.shields.io/badge/Swift-6%20toolchain-orange)
![Xcode](https://img.shields.io/badge/Xcode-26%2B-blue)

SpatialMemories is an Apple Vision Pro app that turns a photo library into events you can stand inside.
It groups photos and videos on the device, places them around you, plays 2D and spatial video,
gives flat photos depth, shows 3D scans, and pins memories to real walls and tables.
Where you stood and looked around, it rebuilds the place around you from your ordinary photos.

[![Photos fly out into a living room and become the square in Ulm where they were taken](docs/images/stand-there-again.gif)](docs/video/stand-there-again.mp4)

_[Watch the demo](docs/video/stand-there-again.mp4), 79 seconds with sound, or
[download it in 1080p](docs/video/stand-there-again-1080p.mp4?raw=true). It was filmed in the visionOS simulator in slow motion and is
shown at normal speed, because the simulator's recorder drops frames. Waiting times are shortened. A script opened the scenes, turned the view
and moved the objects. The photos are real, but those of places were cut out of 360° photographs and their compass directions are simulated.
[More about them](#optional-demo-photos). Pinning, hand tracking and spatial video are not shown, because they need a headset._

## Stand there again

An iPhone saves more with a photo than the picture: which way the camera faced, how it was tilted and how wide
the lens was. When someone takes a few photos from one place, that is enough to put the place back together.

1. **Hang.** Each photo appears in the direction it was taken, at the size the real view had.
2. **Line up.** A compass is easily several degrees off, so overlapping photos are compared and turned until they agree, tilt included.
3. **Fill.** Colours from the photos spread softly into the gaps. No scenery is invented.

Then you can turn, replay the photos in the order they were taken, step to the next spot, and see where the sun stood.

![The same 16 photos placed by compass alone, and after lining up](docs/images/stand-there-again.jpg)

_Both strips are 360° views of the same 16 photos, drawn by `DemoScene panorama`._

With simulated compass errors, the typical mismatch between overlapping photos fell from 8.9° to 0.05° on 96 photos cut
from real 360° photographs, and 93 of them lined up. Those share one exact viewpoint, which makes them easy. On 302 generated
photos taken while moving about, it fell from 7.8° to 0.6°. Photos taken by hand have not been measured yet.
[How this was measured](docs/measurements.md#lining-up-photos).

It works for photos that kept their compass direction and location. Edited copies usually do; screenshots and photos
from messaging apps usually do not. Photos of things close by line up less well than views. The app checks the match
first: it offers a place only when its photos really fit together, and leaves out the ones that do not.

## Features

- **Automatic events.** Photos are grouped by time, place and visual similarity, with titles such as "Paris, May 30, 2026".
- **Three layouts.** An arc around you, a timeline on the wall, or a stack to flip through.
- **A darker room.** The room dims while one photo or video is open, like a cinema.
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

![A 3D scan of a skull in the space, with the photos it was made from in an arc](docs/images/scan.jpg)

_All of these show real photos, listed under [Credits](#credits)._

## Status

| Area | State |
|---|---|
| Build | Builds with Xcode 26.6 for the device and the simulator |
| Tests | 101 MemoryKit tests pass on macOS, covering 99.6% of the package's lines |
| Simulator | Browsing, filters, layouts, depth, video and 3D objects have been run in the visionOS 26.5 simulator |
| Stand there again | Run in the visionOS 26.5 simulator with a real photo library, and with photos cut from real 360° photographs of six places. The alignment is tested on macOS |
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
| Media | PhotoKit, AVFoundation, ImageIO |
| Quality | XCTest, Swift Testing, GitHub Actions |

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
    Photos --> Spots[SpotIndexer<br>directions from photo files] --> Vantage[VantageKit<br>spots, alignment, sun] --> Space
    Depth[DepthService<br>Core ML] --> Mesh[ParallaxRenderer<br>Metal + LowLevelMesh] --> Space
    Playback[PlaybackKit<br>player pool, scrubber] --> Space
    ARKit[WorldService<br>planes, anchors, hands] --> Space
```

`MemoryKit` is a Swift package with four libraries that know nothing about RealityKit or PhotoKit,
so their tests run without a simulator.

| Library | What it does |
|---|---|
| MemoryCore | Models, event clustering, embedding cache, pins, depth maps, statistics |
| LayoutKit | The three layouts, wall and table snapping, the grid mesh |
| PlaybackKit | Preloaded player pool, scrubbing, start-time log |
| VantageKit | Photo directions, finding spots, lining photos up, filling gaps, the sun's position |

To add a kind of memory, conform a type to `MemoryContent` and register it in `MemoryContentRegistry`.

### How events are made

1. Photos are split where there is a gap of more than 4 hours or a jump of more than 50 km.
2. Neighbouring groups that look alike are merged, using Vision feature prints. This joins a trip split by a night's sleep.
3. Groups of one or two photos are folded into a nearby event.

### Project layout

```
SpatialMemories/      The app: views, immersive space, depth, playback, Lab
MemoryKit/            Swift package with the tested logic
Tools/                Depth model converter, coverage script, Object Capture tool, demo scene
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

### Optional: demo photos

Without suitable photos of your own, make some and drag the files onto the simulator. The first command invents an evening
at a lake. The second cuts ordinary-sized photos out of real 360° photographs, as in the demo.

```sh
cd Tools/DemoScene
swift run -c release DemoScene event ./lake
swift run -c release DemoScene places ./panoramas ./photos
```

For `places`, download the 16K EXR and the tonemapped JPG of any place under [Credits](#credits) from Poly Haven into one folder,
named like `ulmer_muenster.exr` and `ulmer_muenster.jpg`. The tool works out north from the sun in the picture and gives each
photo the direction, tilt and lens an iPhone would save, with simulated errors.

## Using the app

1. Allow access to your photos. They appear grouped by event.
2. Click **Videos** or **Spatial** to filter them.
3. Click **Open in space** to stand inside an event, or click one photo or video to open it directly.
4. Click **Stand there again** on an event to stand where its photos were taken. The button appears only when an event has suitable photos, and the filter of the same name lists those events.
5. Use the panel in front of you to change the layout, control a video or go back.
6. On a headset, drag a memory to a wall or table to pin it.
7. Click **Leave** to return to the window.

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

The pictures and the demo use these works:

- 360° photographs from [Poly Haven](https://polyhaven.com), CC0:
  [Venetian Crossroads](https://polyhaven.com/a/venetian_crossroads), [San Giuseppe Bridge](https://polyhaven.com/a/san_giuseppe_bridge)
  and [Venice Sunset](https://polyhaven.com/a/venice_sunset) by Greg Zaal and Rico Cilliers,
  [Tears of Steel Bridge](https://polyhaven.com/a/tears_of_steel_bridge) by Greg Zaal,
  [Quattro Canti](https://polyhaven.com/a/quattro_canti) and [Ulmer Muenster](https://polyhaven.com/a/ulmer_muenster) by Andreas Mischok.
  Ordinary photos were cut out of them.
- The skull: [Photogrammetry Test Set: Skull - Turntable - Strong Lights - White Background - Dotted](https://github.com/AlansCodeLog/photogrammetry-test-sets)
  by [alansartlog](https://alansartlog.com), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The 3D model was made from its photos with `PhotogrammetryCLI`.
- Birds in Florida: [NASA/Glenn Benson](https://images.nasa.gov/details/KSC-20190925-PH-GEB01_0006), made smaller.
- The launch photos in the library: [NASA/Kim Shiflett](https://images.nasa.gov/details/KSC-20180206-PH_KLS02_0183), made smaller.
- The launch video: [NASA/Cory S Huston](https://images.nasa.gov/details/KSC-20260830-MH-CSH01-0001-Roman_Space_Telescope_Launch_High_Speed_Footage), shortened and cropped.
  An approximate location was added to the NASA photos and the video, so that the app could name the place.
- Eagles in the library: NASA, shortened and cropped.
- The music was written for this demo, as code.

NASA does not endorse this app.

## License

The code in this repository is released under the [MIT License](LICENSE). The pictures and the demo contain the works listed above, under their own terms.

The Depth Anything V2 Small model is not part of this repository and is not covered by it. The model has its own license, the Apache License 2.0, which applies when you download and convert it with `Tools/convert_depth.py`.
