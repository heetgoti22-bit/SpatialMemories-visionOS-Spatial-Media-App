import SwiftUI

struct PlayerControlsView: View {
    let videos: VideoStage
    @State private var isScrubbing = false
    @State private var position = 0.0

    var body: some View {
        switch videos.state {
        case .idle:
            EmptyView()
        case .loading(let progress):
            if let progress {
                ProgressView("Downloading from iCloud", value: progress).frame(width: 320)
            } else {
                ProgressView("Loading video")
            }
        case .failed:
            Label("This video could not be played.", systemImage: "exclamationmark.triangle")
        case .ready:
            controls
        }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            if let preview = videos.scrubPreview {
                Image(decorative: preview, scale: 1).resizable().scaledToFit()
                    .frame(height: 90)
                    .clipShape(.rect(cornerRadius: 8))
            }
            HStack(spacing: 16) {
                Button(videos.isPlaying ? "Pause" : "Play",
                       systemImage: videos.isPlaying ? "pause.fill" : "play.fill") { videos.togglePlayback() }
                    .labelStyle(.iconOnly)
                Text(Self.clock(shownTime)).monospacedDigit()
                    .accessibilityHidden(true)
                Slider(value: Binding { shownTime } set: { newValue in
                    position = newValue
                    if isScrubbing { videos.scrub(to: newValue) } else { videos.finishScrubbing(at: newValue) }
                }, in: 0...max(videos.duration, 0.1)) { editing in
                    if editing { position = videos.time }
                    isScrubbing = editing
                    if !editing { videos.finishScrubbing(at: position) }
                }
                .frame(width: 340)
                .accessibilityLabel("Position")
                .accessibilityValue("\(Self.clock(shownTime)) of \(Self.clock(videos.duration))")
                Text(Self.clock(videos.duration)).monospacedDigit()
                    .accessibilityHidden(true)
                if videos.isSpatial { Label("Spatial", systemImage: "view.3d").font(.caption) }
            }
        }
    }

    private var shownTime: Double { isScrubbing ? position : min(videos.time, max(videos.duration, 0.1)) }

    static func clock(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond))
    }
}

/// A small play and pause button that follows the left wrist while a video is open.
struct WristControl: View {
    let videos: VideoStage

    var body: some View {
        Button(videos.isPlaying ? "Pause" : "Play",
               systemImage: videos.isPlaying ? "pause.fill" : "play.fill") { videos.togglePlayback() }
            .labelStyle(.iconOnly)
            .padding(8)
            .glassBackgroundEffect()
    }
}
