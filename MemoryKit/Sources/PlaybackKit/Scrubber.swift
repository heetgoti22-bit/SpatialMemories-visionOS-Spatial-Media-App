/// Anything that can jump to a time.
@MainActor
public protocol Seekable: AnyObject {
    /// Returns once the seek has finished or was replaced by a newer one.
    func seek(toSeconds seconds: Double, tolerance: Double) async
}

/// Turns a stream of drag positions into seeks without flooding the player.
///
/// Only one loose seek is in flight at a time, and the newest position always wins.
@MainActor
public final class Scrubber {
    /// How far off a seek may land while dragging. Bigger is faster.
    public var looseTolerance = 0.5
    public private(set) var isSeeking = false
    private var pending: Double?

    public init() {}

    public func scrub(to seconds: Double, on player: any Seekable) {
        pending = seconds
        guard !isSeeking else { return }
        isSeeking = true
        Task {
            while let target = pending {
                pending = nil
                await player.seek(toSeconds: target, tolerance: looseTolerance)
            }
            isSeeking = false
        }
    }

    /// Call when the finger lifts: drops waiting positions and lands exactly on `seconds`.
    public func finish(at seconds: Double, on player: any Seekable) async {
        pending = nil
        await player.seek(toSeconds: seconds, tolerance: 0)
    }
}
