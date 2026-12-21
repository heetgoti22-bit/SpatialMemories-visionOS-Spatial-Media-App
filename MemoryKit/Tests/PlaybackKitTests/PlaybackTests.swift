import XCTest
@testable import PlaybackKit

@MainActor
private final class FakePlayer {
    let name: String
    init(_ name: String) { self.name = name }
}

@MainActor
final class PlayerPoolTests: XCTestCase {
    private var released: [String] = []
    private var made: [String] = []

    private func makePool(capacity: Int = 3) -> PlayerPool<FakePlayer> {
        PlayerPool(capacity: capacity) { self.released.append($0.name) }
    }

    private func prepare(_ ids: String..., in pool: PlayerPool<FakePlayer>) async {
        for id in ids {
            await pool.prepare(id: id) {
                self.made.append(id)
                return FakePlayer(id)
            }
        }
    }

    func testCapacityAndEvictionOrder() async {
        let pool = makePool()
        await prepare("a", "b", "c", in: pool)
        XCTAssertNotNil(pool.player(for: "a")) // "b" is now the least recently used.
        await prepare("d", in: pool)
        XCTAssertEqual(released, ["b"])
        XCTAssertEqual(pool.readyIDs, ["c", "a", "d"])
        XCTAssertNil(pool.player(for: "b"))
    }

    func testReadyPlayerIsReused() async {
        let pool = makePool()
        await prepare("a", "a", in: pool)
        XCTAssertEqual(made, ["a"])
    }

    func testSimultaneousRequestsShareOneLoad() async {
        let pool = makePool()
        let make: @MainActor () async -> FakePlayer? = {
            self.made.append("a")
            await Task.yield()
            return FakePlayer("a")
        }
        async let first: Void = { _ = await pool.prepare(id: "a", make: make) }()
        async let second: Void = { _ = await pool.prepare(id: "a", make: make) }()
        _ = await (first, second)
        XCTAssertEqual(made, ["a"])
        XCTAssertEqual(pool.readyIDs, ["a"])
    }

    func testActivePlayerIsNeverEvicted() async {
        let pool = makePool(capacity: 1)
        await prepare("a", in: pool)
        pool.setActive("a")
        await prepare("b", in: pool)
        XCTAssertEqual(pool.readyIDs, ["a"])
        pool.setActive(nil)
        await prepare("c", in: pool)
        XCTAssertEqual(pool.readyIDs, ["c"])
        XCTAssertEqual(released, ["b", "a"])
    }

    func testFailedLoadCanBeRetried() async {
        let pool = makePool()
        let failed = await pool.prepare(id: "a") { nil }
        XCTAssertNil(failed)
        await prepare("a", in: pool)
        XCTAssertEqual(pool.readyIDs, ["a"])
    }

    func testRemoveAllReleasesPlayersStillLoading() async {
        let pool = makePool()
        await prepare("a", in: pool)
        let (gate, open) = AsyncStream<Void>.makeStream()
        let loading = Task {
            _ = await pool.prepare(id: "b") {
                for await _ in gate { break }
                return FakePlayer("b")
            }
        }
        await Task.yield()
        pool.removeAll()
        open.yield()
        open.finish()
        await loading.value
        XCTAssertEqual(released, ["a", "b"])
        XCTAssertTrue(pool.readyIDs.isEmpty)
    }
}

@MainActor
private final class FakeSeeker: Seekable {
    private(set) var seeks: [Double] = []
    private(set) var tolerances: [Double] = []
    private(set) var peak = 0
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func seek(toSeconds seconds: Double, tolerance: Double) async {
        seeks.append(seconds)
        tolerances.append(tolerance)
        running += 1
        peak = max(peak, running)
        await withCheckedContinuation { waiting.append($0) }
        running -= 1
    }

    func completeSeek() async {
        waiting.removeFirst().resume()
        for _ in 0..<10 { await Task.yield() }
    }
}

@MainActor
final class ScrubberTests: XCTestCase {
    func testOneSeekAtATimeAndNewestWins() async {
        let player = FakeSeeker(), scrubber = Scrubber()
        scrubber.scrub(to: 1, on: player)
        for _ in 0..<10 { await Task.yield() }
        for target in [2.0, 3, 4] { scrubber.scrub(to: target, on: player) }
        XCTAssertEqual(player.seeks, [1])
        await player.completeSeek()
        XCTAssertEqual(player.seeks, [1, 4])
        await player.completeSeek()
        XCTAssertFalse(scrubber.isSeeking)
        XCTAssertEqual(player.peak, 1)
        XCTAssertEqual(player.tolerances, [0.5, 0.5])
    }

    func testFinishIsExactAndDropsWaitingPositions() async {
        let player = FakeSeeker(), scrubber = Scrubber()
        scrubber.scrub(to: 1, on: player)
        for _ in 0..<10 { await Task.yield() }
        scrubber.scrub(to: 2, on: player)
        let finish = Task { await scrubber.finish(at: 9, on: player) }
        for _ in 0..<10 { await Task.yield() }
        await player.completeSeek()
        await player.completeSeek()
        await finish.value
        XCTAssertEqual(player.seeks, [1, 9])
        XCTAssertEqual(player.tolerances.last, 0)
    }
}

final class StartTimeLogTests: XCTestCase {
    func testMedianPerMode() {
        var log = StartTimeLog()
        XCTAssertNil(log.median(.naive))
        for value in [30.0, 10, 20] { log.record(milliseconds: value, mode: .naive) }
        for value in [4.0, 2] { log.record(milliseconds: value, mode: .preloaded) }
        XCTAssertEqual(log.median(.naive), 20)
        XCTAssertEqual(log.median(.preloaded), 3)
        XCTAssertEqual(log.count(.naive), 3)
        log.reset()
        XCTAssertEqual(log.count(.naive), 0)
    }
}
