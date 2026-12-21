#if canImport(AVFoundation)
import AVFoundation

extension AVPlayer: Seekable {
    public func seek(toSeconds seconds: Double, tolerance: Double) async {
        let slack = CMTime(seconds: tolerance, preferredTimescale: 600)
        _ = await seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                       toleranceBefore: slack, toleranceAfter: slack)
    }
}

extension AVPlayer {
    /// Builds a player whose first frames are already decoded, or `nil` when the video cannot play.
    public static func preloaded(asset: AVAsset) async -> AVPlayer? {
        guard (try? await asset.load(.isPlayable)) == true else { return nil }
        let item = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: item)
        for await status in item.statusUpdates() where status != .unknown { break }
        guard item.status == .readyToPlay, !Task.isCancelled else {
            player.replaceCurrentItem(with: nil)
            return nil
        }
        // Preroll raises an exception unless the player itself is ready and paused.
        if player.status == .readyToPlay, player.rate == 0 {
            _ = await player.preroll(atRate: 1)
        }
        return player
    }

    /// Changes the volume in small steps so sound never cuts hard.
    public func rampVolume(to target: Float, duration: Double = 0.3) async {
        let start = volume
        let steps = 15
        for step in 1...steps {
            guard (try? await Task.sleep(for: .seconds(duration / Double(steps)))) != nil else { return }
            volume = start + (target - start) * Float(step) / Float(steps)
        }
    }

    /// Suspends until the player is really playing. Returns `false` on failure or after `timeout` seconds.
    public func waitUntilPlaying(timeout: Double = 20) async -> Bool {
        let updates = AsyncStream<AVPlayer.TimeControlStatus> { continuation in
            let observation = observe(\.timeControlStatus, options: [.initial, .new]) { player, _ in
                continuation.yield(player.timeControlStatus)
            }
            let timer = Task {
                try? await Task.sleep(for: .seconds(timeout))
                continuation.finish()
            }
            continuation.onTermination = { _ in
                observation.invalidate()
                timer.cancel()
            }
        }
        for await status in updates where status == .playing { return true }
        return false
    }
}

extension AVPlayerItem {
    func statusUpdates() -> AsyncStream<AVPlayerItem.Status> {
        AsyncStream { continuation in
            let observation = observe(\.status, options: [.initial, .new]) { item, _ in
                continuation.yield(item.status)
            }
            continuation.onTermination = { _ in observation.invalidate() }
        }
    }
}
#endif
