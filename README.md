# SpatialMemories

SpatialMemories is a visionOS app that turns a photo library into events you can stand in the middle of.
It groups photos on device, plays 2D and spatial video, gives flat photos depth, shows 3D scans,
and pins memories to real walls and tables.

## Status

The code for every phase of the plan is written, builds with Xcode 26.6 and runs in the visionOS simulator.
It has not been run on a Vision Pro.
On macOS, MemoryKit's 68 tests pass and cover 99.5% of its lines.
No performance number has been measured and no user study has been run, so none is claimed here.
See [docs/measurements.md](docs/measurements.md) and [docs/device-sessions.md](docs/device-sessions.md) for what is left.

## How it fits together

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
so their tests run in seconds without a simulator.

| Library | What it does |
|---|---|
| MemoryCore | Models, event clustering, embedding cache, pins, depth maps, statistics |
| LayoutKit | The three layouts, wall and table snapping, the grid mesh |
| PlaybackKit | Preloaded player pool, scrubbing, start-time log |

To add a kind of memory, conform a type to `MemoryContent` and register it in `MemoryContentRegistry`.

## Build it

You need an Apple silicon Mac and Xcode 26 or later with the visionOS platform. The app runs on visionOS 2 or later.
Xcode also needs the Metal Toolchain, a separate download: `xcodebuild -downloadComponent MetalToolchain`.

1. Open `SpatialMemories.xcodeproj` and run the SpatialMemories scheme.
2. Optional, for depth: create the Core ML model. It is not in Git because of its size.

   ```sh
   python3.12 -m venv .venv && source .venv/bin/activate
   pip install -r Tools/requirements.txt
   python Tools/convert_depth.py
   ```

   Without the model the app works, and photos stay flat.
3. Optional, for 3D objects: turn about 40 photos of one object into a USDZ file on a Mac,
   then add it with the cube button next to an event.

   ```sh
   cd Tools/PhotogrammetryCLI
   swift run -c release PhotogrammetryCLI ./mug_photos ./mug.usdz
   ```

Run the package tests with `swift test` in `MemoryKit`.

The Simulator has no plane detection, hand tracking or Neural Engine. There, pinning is unavailable
and photos are grouped by time and place only.

## Privacy

Photos and videos never leave your devices. The one thing sent out is an event's coordinates, to Apple,
to look up its place name; Settings can turn that off. See [PRIVACY.md](PRIVACY.md).

## Credits

Depth estimation uses [Depth Anything V2 Small](https://huggingface.co/depth-anything/Depth-Anything-V2-Small-hf)
by Yang et al., under the Apache License 2.0.
