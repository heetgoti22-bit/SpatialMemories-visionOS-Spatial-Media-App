import Foundation
import Testing
@testable import VantageKit

private let view = FieldOfView(focalLength35mm: 26, width: 4, height: 3)!

private func shot(_ id: String, minute: Double = 0, heading: Double = 0, latitude: Double? = 46, longitude: Double? = 8) -> Shot {
    Shot(id: id, date: Date(timeIntervalSince1970: minute * 60), latitude: latitude, longitude: longitude,
         tag: CameraTag(pose: ViewPose(heading: heading.radians), fieldOfView: view, hasGravity: true))
}

struct SpotFinderTests {
    @Test func findsAPlaceWhereSomeoneLookedAround() {
        let spots = SpotFinder().spots(in: [shot("c", minute: 2, heading: 100), shot("a", heading: 0), shot("b", minute: 1, heading: 50)])
        #expect(spots.map { $0.shots.map(\.id) } == [["a", "b", "c"]])
        #expect(spots.first?.id == "a")
        #expect((0.45...0.5).contains(spots.first?.coverage ?? 0))
    }

    @Test func splitsByDistanceAndTime() {
        let here = [0.0, 50, 100].map { shot("h\(Int($0))", minute: $0 / 50, heading: $0) }
        let there = [0.0, 50, 100].map { shot("t\(Int($0))", minute: 4 + $0 / 50, heading: $0, latitude: 46.001) }
        let later = [0.0, 50, 100].map { shot("l\(Int($0))", minute: 90 + $0 / 50, heading: $0, latitude: 46.001) }
        #expect(SpotFinder().spots(in: here + there + later).map(\.id) == ["h0", "t0", "l0"])
    }

    @Test func photosWithoutAPlaceJoinByTime() {
        let shots = [0.0, 50, 100].map { shot("\(Int($0))", heading: $0, latitude: nil, longitude: nil) }
        #expect(SpotFinder().spots(in: shots).count == 1)
        #expect(shots[0].metres(to: shots[1]) == nil)
    }

    @Test func ignoresPlacesWithTooFewOrTooSimilarPhotos() {
        #expect(SpotFinder().spots(in: [shot("a"), shot("b", heading: 60)]).isEmpty)
        // A burst counts as one photo.
        #expect(SpotFinder().spots(in: (0..<9).map { shot("\($0)", heading: Double($0) * 0.1) }).isEmpty)
        #expect(SpotFinder().spots(in: []).isEmpty)
    }

    @Test func keepsMemoryInCheck() {
        let shots = (0..<90).map { shot("\($0)", minute: Double($0) / 60, heading: Double($0) * 4) }
        #expect(SpotFinder().spots(in: shots).first?.shots.count == 40)
    }

    @Test func distancesAreInMetres() throws {
        let metres = try #require(shot("a").metres(to: shot("b", latitude: 46.001)))
        #expect(abs(metres - 111.2) < 0.1)
    }
}
