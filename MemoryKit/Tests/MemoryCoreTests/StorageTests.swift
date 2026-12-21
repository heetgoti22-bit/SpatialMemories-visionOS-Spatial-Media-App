import XCTest
@testable import MemoryCore

final class StorageTests: XCTestCase {
    private let day = Date(timeIntervalSince1970: 86_400)
    private var url: URL!

    override func setUp() {
        url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: url)
    }

    func testEmbeddingsSaveAndLoad() throws {
        var cache = EmbeddingCache()
        cache.store([1, -2.5, .pi], modified: day, for: "photo/é/L0/001")
        cache.store(nil, modified: day, for: "broken")
        try cache.save(to: url)
        let loaded = EmbeddingCache.load(from: url)
        XCTAssertEqual(loaded, cache)
        XCTAssertEqual(loaded.vectors, ["photo/é/L0/001": [1, -2.5, .pi]])
    }

    func testOnlyNewAndEditedPhotosAreStale() {
        var cache = EmbeddingCache()
        cache.store([1], modified: day, for: "same")
        cache.store([1], modified: day, for: "edited")
        cache.store(nil, modified: day, for: "failed")
        let library = [("same", day), ("edited", day + 1), ("new", day), ("failed", day)].map { (id: $0.0, modified: $0.1) }
        XCTAssertEqual(cache.staleIDs(in: library), ["edited", "new"])
        cache.prune(keeping: ["same"])
        XCTAssertEqual(Array(cache.entries.keys), ["same"])
    }

    func testDamagedCacheLoadsAsEmpty() throws {
        var cache = EmbeddingCache()
        cache.store([1, 2, 3], modified: day, for: "a")
        let good = cache.encoded()
        for length in 0..<good.count {
            XCTAssertThrowsError(try EmbeddingCache(decoding: good.prefix(length)))
        }
        try Data("not a cache".utf8).write(to: url)
        XCTAssertEqual(EmbeddingCache.load(from: url), EmbeddingCache())
        XCTAssertEqual(EmbeddingCache.load(from: url.appendingPathExtension("missing")), EmbeddingCache())
    }

    func testPinsSaveAndRestore() throws {
        var pins = PinStore()
        let first = UUID(), second = UUID()
        pins.pin(photoID: "a", to: first)
        pins.pin(photoID: "b", to: second)
        XCTAssertEqual(pins.unpin(anchorID: second), "b")
        XCTAssertNil(pins.unpin(anchorID: second))
        try pins.save(to: url)
        let loaded = PinStore.load(from: url)
        XCTAssertEqual(loaded, pins)
        XCTAssertEqual(loaded[first], "a")
        XCTAssertNil(loaded[second])
        XCTAssertEqual(PinStore.load(from: url.appendingPathExtension("missing")), PinStore())
    }
}

final class DepthMapTests: XCTestCase {
    func testNormalisesToFullRange() throws {
        let map = try XCTUnwrap(DepthMap(raw: [2, 4, 6, 10], width: 2, height: 2, blurRadius: 0))
        XCTAssertEqual(map.values, [0, 16384, 32768, 65535])
        XCTAssertEqual(map.sample(u: 1, v: 1), 1)
        XCTAssertEqual(map.sample(u: 0.5, v: 0), 0.125, accuracy: 0.001)
        XCTAssertEqual(map.sample(u: -3, v: 9), 0.5, accuracy: 0.001)
    }

    func testFlatAndInvalidInput() {
        XCTAssertEqual(DepthMap(raw: [3, 3, 3, 3], width: 2, height: 2)?.values, [0, 0, 0, 0])
        XCTAssertEqual(DepthMap(raw: [0, .nan, 1, 1], width: 2, height: 2, blurRadius: 0)?.values, [0, 0, 65535, 65535])
        XCTAssertNil(DepthMap(raw: [1], width: 2, height: 2))
        XCTAssertNil(DepthMap(raw: [.nan], width: 1, height: 1))
    }

    func testBlurSpreadsAPointEvenlyInBothDirections() {
        var image = [Float](repeating: 0, count: 25)
        image[12] = 9
        let blurred = DepthMap.boxBlur(image, width: 5, height: 5, radius: 1)
        for y in 0..<5 {
            for x in 0..<5 {
                XCTAssertEqual(blurred[y * 5 + x], (1...3).contains(x) && (1...3).contains(y) ? 1 : 0, accuracy: 1e-5)
            }
        }
    }

    func testBlurKeepsAConstantImageOnAWideMap() {
        let blurred = DepthMap.boxBlur(.init(repeating: 0.5, count: 12), width: 6, height: 2, radius: 3)
        for value in blurred { XCTAssertEqual(value, 0.5, accuracy: 1e-5) }
    }

    func testRoundTrip() throws {
        let map = try XCTUnwrap(DepthMap(raw: [1, 2, 3, 4, 5, 6], width: 3, height: 2))
        XCTAssertEqual(DepthMap(decoding: map.encoded()), map)
        XCTAssertNil(DepthMap(decoding: map.encoded().dropLast()))
        XCTAssertNil(DepthMap(decoding: Data()))
    }
}
