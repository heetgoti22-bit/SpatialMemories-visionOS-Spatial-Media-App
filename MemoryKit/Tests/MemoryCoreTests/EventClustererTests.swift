import XCTest
@testable import MemoryCore

private let tahoe = (39.0968, -120.0324)
private let sanJose = (37.3382, -121.8863)

private func item(_ id: String, hours: Double, at place: (Double, Double)? = nil, video: Bool = false) -> PhotoItem {
    PhotoItem(id: id, date: Date(timeIntervalSince1970: hours * 3600),
              latitude: place?.0, longitude: place?.1, isVideo: video)
}

private func ids(_ groups: [[PhotoItem]]) -> [[String]] { groups.map { $0.map(\.id) } }

final class EventClustererTests: XCTestCase {
    private let clusterer = EventClusterer()

    func testEmptyInput() {
        XCTAssertTrue(clusterer.cluster([]).isEmpty)
        XCTAssertTrue(EventBuilder().events(from: []).isEmpty)
    }

    func testSplitsOnLongTimeGapWhateverTheInputOrder() {
        let items = [item("c", hours: 6), item("a", hours: 0), item("b", hours: 0.2)]
        XCTAssertEqual(ids(clusterer.splitByTimeAndPlace(items)), [["a", "b"], ["c"]])
    }

    func testGapOfExactlyTheLimitDoesNotSplit() {
        XCTAssertEqual(clusterer.splitByTimeAndPlace([item("a", hours: 0), item("b", hours: 4)]).count, 1)
    }

    func testSplitsOnDistance() {
        let items = [item("a", hours: 0, at: sanJose), item("b", hours: 3, at: tahoe)]
        XCTAssertEqual(clusterer.splitByTimeAndPlace(items).count, 2)
    }

    func testPhotoWithoutLocationDoesNotHideAJump() {
        let items = [item("a", hours: 0, at: sanJose), item("b", hours: 1), item("c", hours: 3, at: tahoe)]
        XCTAssertEqual(ids(clusterer.splitByTimeAndPlace(items)), [["a", "b"], ["c"]])
    }

    func testHaversineDistance() throws {
        // One degree of latitude is about 111.2 km.
        let km = try XCTUnwrap(kilometers(item("a", hours: 0, at: (0, 0)), item("b", hours: 0, at: (1, 0))))
        XCTAssertEqual(km, 111.195, accuracy: 0.01)
        XCTAssertNil(kilometers(item("a", hours: 0), item("b", hours: 0, at: tahoe)))
    }

    func testMergesSimilarNeighboursAcrossANight() {
        let groups = [[item("a", hours: 0)], [item("b", hours: 10)], [item("c", hours: 20)]]
        let vectors: [String: [Float]] = ["a": [0, 0], "b": [0.1, 0], "c": [5, 5]]
        XCTAssertEqual(ids(clusterer.mergeSimilar(groups, vectors: vectors)), [["a", "b"], ["c"]])
    }

    func testDoesNotMergeWhenTooFarApartInTimeOrPlace() {
        let vectors: [String: [Float]] = ["a": [0], "b": [0]]
        XCTAssertEqual(clusterer.mergeSimilar([[item("a", hours: 0)], [item("b", hours: 25)]], vectors: vectors).count, 2)
        let places = [[item("a", hours: 0, at: sanJose)], [item("b", hours: 10, at: tahoe)]]
        XCTAssertEqual(clusterer.mergeSimilar(places, vectors: vectors).count, 2)
    }

    func testDoesNotMergeWithoutVectors() {
        XCTAssertEqual(clusterer.mergeSimilar([[item("a", hours: 0)], [item("b", hours: 5)]], vectors: [:]).count, 2)
    }

    func testAbsorbsTinyGroupIntoNearerNeighbour() {
        let big1 = (0..<3).map { item("x\($0)", hours: Double($0)) }
        let tiny = [item("t", hours: 10)]
        let big2 = (0..<3).map { item("y\($0)", hours: 12 + Double($0)) }
        XCTAssertEqual(ids(clusterer.absorbTinyGroups([big1, tiny, big2])),
                       [["x0", "x1", "x2"], ["t", "y0", "y1", "y2"]])
        XCTAssertEqual(ids(clusterer.absorbTinyGroups([big1, tiny])), [["x0", "x1", "x2", "t"]])
    }

    func testTinyGroupsChainTogether() {
        XCTAssertEqual(ids(clusterer.absorbTinyGroups([[item("a", hours: 0)], [item("b", hours: 5)], [item("c", hours: 10)]])),
                       [["a", "b", "c"]])
    }

    func testLonelyTinyGroupStaysOnItsOwn() {
        XCTAssertEqual(clusterer.absorbTinyGroups([[item("a", hours: 0)], [item("b", hours: 1000)]]).count, 2)
    }

    func testNoPhotoIsLostOrDuplicated() {
        let items: [PhotoItem] = (0..<500).map { index in
            let hours = Double((index * 7919) % 2000)
            return item("p\(index)", hours: hours, at: index % 3 == 0 ? tahoe : nil)
        }
        let vectors: [String: [Float]] = Dictionary(uniqueKeysWithValues: items.map { photo in
            (photo.id, [Float(photo.date.timeIntervalSince1970 / 1e6)])
        })
        let result = clusterer.cluster(items, vectors: vectors).flatMap { $0 }
        XCTAssertEqual(result.count, 500)
        XCTAssertEqual(Set(result), Set(items))
        XCTAssertEqual(result.map(\.date), result.map(\.date).sorted())
    }
}

final class FeatureVectorTests: XCTestCase {
    func testDistance() {
        XCTAssertEqual(FeatureVector.distance([0, 0], [3, 4]), 5)
        XCTAssertEqual(FeatureVector.distance([1], [1, 2]), .infinity)
    }

    func testMean() {
        XCTAssertEqual(FeatureVector.mean([[0, 2], [2, 4], [9]]), [1, 3])
        XCTAssertNil(FeatureVector.mean([]))
    }
}

final class EventBuilderTests: XCTestCase {
    private let builder = EventBuilder(locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!)

    func testNewestEventComesFirstAndIDsAreStable() {
        let items = (0..<3).map { item("a\($0)", hours: Double($0)) } + (0..<3).map { item("b\($0)", hours: 500 + Double($0)) }
        let first = builder.events(from: items)
        XCTAssertEqual(first.map { $0.items[0].id }, ["b0", "a0"])
        XCTAssertEqual(first.map(\.id), builder.events(from: items.reversed()).map(\.id))
        XCTAssertNotEqual(first[0].id, first[1].id)
    }

    func testCoverIsClosestToAverageAndPrefersStills() {
        let group = [item("a", hours: 0), item("b", hours: 1), item("v", hours: 2, video: true), item("c", hours: 3)]
        let vectors: [String: [Float]] = ["a": [0], "b": [4], "v": [5], "c": [10]]
        XCTAssertEqual(EventBuilder.coverID(for: group, vectors: vectors), "b")
        XCTAssertEqual(EventBuilder.coverID(for: group, vectors: [:]), "b")
        XCTAssertEqual(EventBuilder.coverID(for: [group[2]], vectors: vectors), "v")
    }

    func testTitle() {
        let group = [item("a", hours: 0), item("b", hours: 30)]
        XCTAssertTrue(builder.title(for: group, place: "Lake Tahoe").hasPrefix("Lake Tahoe, Jan 1"))
        XCTAssertTrue(builder.title(for: group, place: nil).hasPrefix("Jan 1"))
        XCTAssertEqual(builder.title(for: [], place: "Lake Tahoe"), "Lake Tahoe")
    }

    func testPlaceNamesAreSharedNearby() {
        var places = PlaceCache()
        places.setName("Lake Tahoe", latitude: tahoe.0, longitude: tahoe.1)
        XCTAssertEqual(places.name(for: [item("x", hours: 0), item("a", hours: 0, at: (39.0967, -120.0325))]), "Lake Tahoe")
        XCTAssertNil(places.name(for: [item("a", hours: 0, at: sanJose)]))
        XCTAssertNil(places.name(for: [item("a", hours: 0)]))
        let event = builder.events(from: [item("a", hours: 0, at: tahoe)], places: places)[0]
        XCTAssertTrue(event.spokenLabel.hasPrefix("Lake Tahoe, Jan 1, 1970"))
        XCTAssertTrue(event.spokenLabel.hasSuffix("1 item"))
    }

    func testFilters() {
        let video = PhotoItem(id: "v", date: .distantPast, isVideo: true)
        let spatial = PhotoItem(id: "s", date: .distantPast, isVideo: true, isSpatial: true)
        let photo = PhotoItem(id: "p", date: .distantPast)
        let events = [[video, spatial, photo], [photo]].map { MemoryEvent(id: UUID(), items: $0, title: "", keyItemID: "p") }
        XCTAssertEqual(MediaFilter.all.apply(to: events).map(\.items.count), [3, 1])
        XCTAssertEqual(MediaFilter.videos.apply(to: events).map(\.items.count), [2])
        XCTAssertEqual(MediaFilter.spatial.apply(to: events).map { $0.items.map(\.id) }, [["s"]])
        XCTAssertEqual(events[0].videos.count, 2)
    }
}
