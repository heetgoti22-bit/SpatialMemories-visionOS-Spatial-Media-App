import AVFoundation
import Observation
import os
import PlaybackKit
import RealityKit

/// Plays one video at a time in the space, with players prepared in advance.
@MainActor
@Observable
final class VideoStage {
    enum State: Equatable {
        case idle
        /// The value is iCloud download progress, 0 to 1, or `nil` when nothing is downloading.
        case loading(Double?)
        case ready
        case failed
    }

    private(set) var state = State.idle
    private(set) var isPlaying = false
    private(set) var isSpatial = false
    private(set) var time = 0.0
    private(set) var duration = 0.0
    /// A small frame shown while scrubbing.
    private(set) var scrubPreview: CGImage?

    /// Called with the time from tap to playing.
    @ObservationIgnored var onStart: ((StartTimeLog.Mode, Double) -> Void)?

    /// Metres. The screen is as large as fits in this; its shape follows from the video.
    /// Without the height limit a portrait video would be taller than the view.
    private static let maxScreen = SIMD2<Float>(0.9, 0.7)

    /// How large to show a video of this size, in any unit.
    static func screenSize(for video: SIMD2<Float>) -> SIMD2<Float> {
        video * (maxScreen / video).min()
    }

    @ObservationIgnored private let pool = PlayerPool<AVPlayer>(capacity: 3) { player in
        player.pause()
        player.replaceCurrentItem(with: nil) // Frees the decoder.
    }
    @ObservationIgnored private let scrubber = Scrubber()
    @ObservationIgnored private let signposter = OSSignposter(subsystem: "com.heetgoti.SpatialMemories",
                                                              category: .pointsOfInterest)
    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var mode = StartTimeLog.Mode.preloaded
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var previews: AVAssetImageGenerator?
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    /// Changes on every open and close, so work for an earlier video knows to stop.
    @ObservationIgnored private var session = 0

    /// Gets players ready before the user asks for them.
    func preload(_ ids: [String]) async {
        for id in ids {
            guard !Task.isCancelled else { return }
            await pool.prepare(id: id) {
                guard let asset = await PhotoLoader.video(id: id) else { return nil }
                return await AVPlayer.preloaded(asset: asset)
            }
        }
    }

    /// Adds the video to `entity` and starts it. `naive` skips the preloading, to measure what it saves.
    func open(id: String, on entity: Entity, mode: StartTimeLog.Mode) async {
        close()
        session += 1
        let current = session
        self.mode = mode
        state = .loading(nil)

        let start = ContinuousClock.now
        let interval = signposter.beginInterval("PlaybackStart")
        let player = await makePlayer(id: id, mode: mode, session: current)
        guard current == session else {
            signposter.endInterval("PlaybackStart", interval)
            if mode == .naive { player?.replaceCurrentItem(with: nil) }
            return
        }
        guard let player, let asset = player.currentItem?.asset else {
            signposter.endInterval("PlaybackStart", interval)
            state = .failed
            return
        }
        self.player = player
        if mode == .preloaded { pool.setActive(id) }

        entity.components.set(OpacityComponent(opacity: 0))
        entity.components.set(VideoPlayerComponent(avPlayer: player))
        player.volume = 0
        player.play()
        let didStart = await player.waitUntilPlaying()
        signposter.endInterval("PlaybackStart", interval)
        guard current == session else { return }
        guard didStart else {
            close()
            state = .failed
            return
        }
        onStart?(mode, (ContinuousClock.now - start).milliseconds)

        state = .ready
        isPlaying = true
        observeTime(of: player)
        await fit(entity)
        guard current == session else { return }
        entity.fade(to: 1)
        Task { await player.rampVolume(to: 1) }
        await loadDetails(of: asset, session: current)
    }

    func togglePlayback() {
        guard let player else { return }
        if player.timeControlStatus == .paused {
            // At the end, play starts over.
            if duration > 0, time >= duration - 0.1 { player.seek(to: .zero) }
            player.play()
        } else {
            player.pause()
        }
        isPlaying = player.timeControlStatus != .paused
    }

    func pause() {
        player?.pause()
        isPlaying = false
    }

    func scrub(to seconds: Double) {
        guard let player else { return }
        time = seconds
        scrubber.scrub(to: seconds, on: player)
        guard previewTask == nil, let previews else { return }
        previewTask = Task {
            let image = try? await previews.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
            if !Task.isCancelled { scrubPreview = image }
            previewTask = nil
        }
    }

    func finishScrubbing(at seconds: Double) {
        previewTask?.cancel()
        scrubPreview = nil
        guard let player else { return }
        time = seconds
        Task { await scrubber.finish(at: seconds, on: player) }
    }

    /// Stops this video but keeps the prepared players.
    func close() {
        session += 1
        previewTask?.cancel()
        previewTask = nil
        previews = nil
        scrubPreview = nil
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let player {
            player.pause()
            if mode == .naive {
                player.replaceCurrentItem(with: nil)
            } else {
                player.seek(to: .zero) // Ready for the next time it is opened.
            }
        }
        player = nil
        pool.setActive(nil)
        state = .idle
        isPlaying = false
        isSpatial = false
        time = 0
        duration = 0
    }

    /// Stops everything and frees every decoder.
    func shutDown() {
        close()
        pool.removeAll()
    }

    private func makePlayer(id: String, mode: StartTimeLog.Mode, session current: Int) async -> AVPlayer? {
        let report: @Sendable (Double) -> Void = { [weak self] fraction in
            Task { @MainActor in
                guard let self, self.session == current, case .loading = self.state else { return }
                self.state = .loading(fraction)
            }
        }
        switch mode {
        case .naive:
            guard let asset = await PhotoLoader.video(id: id, progress: report) else { return nil }
            return AVPlayer(playerItem: AVPlayerItem(asset: asset))
        case .preloaded:
            return await pool.prepare(id: id) {
                guard let asset = await PhotoLoader.video(id: id, progress: report) else { return nil }
                return await AVPlayer.preloaded(asset: asset)
            }
        }
    }

    /// Scales the screen to its size in the space once RealityKit knows how big the video is.
    private func fit(_ entity: Entity) async {
        for _ in 0..<40 {
            if let size = entity.components[VideoPlayerComponent.self]?.playerScreenSize, size.min() > 0 {
                entity.scale = SIMD3(repeating: Self.screenSize(for: size).x / size.x)
                return
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
        entity.scale = SIMD3(repeating: 0.5)
    }

    private func loadDetails(of asset: AVAsset, session current: Int) async {
        let length = (try? await asset.load(.duration))?.seconds ?? 0
        let stereo = (try? await asset.loadTracks(withMediaCharacteristic: .containsStereoMultiviewVideo)) ?? []
        guard current == session else { return }
        duration = length.isFinite ? length : 0
        isSpatial = !stereo.isEmpty
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 240)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
        previews = generator
    }

    private func observeTime(of player: AVPlayer) {
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self] now in
            MainActor.assumeIsolated {
                guard let self, let player = self.player else { return }
                if !self.scrubber.isSeeking { self.time = now.seconds }
                self.isPlaying = player.timeControlStatus != .paused
            }
        }
    }
}
