/// A small least-recently-used cache of players that are ready to start.
///
/// The player type is generic, so the logic is tested without real video.
@MainActor
public final class PlayerPool<Player: AnyObject> {
    public let capacity: Int
    private let release: @MainActor (Player) -> Void
    private var players: [String: Player] = [:]
    /// Least recently used first.
    private var order: [String] = []
    private var inFlight: [String: Task<Void, Never>] = [:]
    /// The playing item is never evicted.
    private var activeID: String?

    /// `release` must free whatever the player holds, such as its decoder.
    public init(capacity: Int = 3, release: @escaping @MainActor (Player) -> Void) {
        self.capacity = max(1, capacity)
        self.release = release
    }

    public var readyIDs: [String] { order }

    /// Gets a player ready in advance. Two calls for the same ID share one load.
    /// `make` returns `nil` when the video cannot be loaded; a later call then tries again.
    @discardableResult
    public func prepare(id: String, make: @escaping @MainActor () async -> Player?) async -> Player? {
        if let ready = player(for: id) { return ready }
        let loading = inFlight[id] ?? Task { @MainActor in
            let player = await make()
            // `removeAll` ran while this was loading: nobody owns the player any more.
            guard !Task.isCancelled else {
                if let player { release(player) }
                return
            }
            inFlight[id] = nil
            guard let player else { return }
            players[id] = player
            touch(id)
            evictIfNeeded()
        }
        inFlight[id] = loading
        await loading.value
        return players[id]
    }

    /// The ready player for this ID, which also marks it as just used.
    public func player(for id: String) -> Player? {
        guard let player = players[id] else { return nil }
        touch(id)
        return player
    }

    /// Protects one ID from eviction while it is on screen. Pass `nil` when playback ends.
    public func setActive(_ id: String?) {
        activeID = id
        evictIfNeeded()
    }

    public func removeAll() {
        inFlight.values.forEach { $0.cancel() }
        inFlight = [:]
        for player in players.values { release(player) }
        players = [:]
        order = []
        activeID = nil
    }

    private func touch(_ id: String) {
        order.removeAll { $0 == id }
        order.append(id)
    }

    private func evictIfNeeded() {
        while order.count > capacity, let index = order.firstIndex(where: { $0 != activeID }) {
            let old = order.remove(at: index)
            if let player = players.removeValue(forKey: old) { release(player) }
        }
    }
}
