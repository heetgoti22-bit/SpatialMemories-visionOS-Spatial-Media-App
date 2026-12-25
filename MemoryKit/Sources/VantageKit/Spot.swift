import Foundation

/// A photo that knows where it was taken and which way it looked.
public struct Shot: Identifiable, Sendable, Hashable {
    public let id: String
    public let date: Date
    public let latitude: Double?
    public let longitude: Double?
    public var tag: CameraTag

    public init(id: String, date: Date, latitude: Double? = nil, longitude: Double? = nil, tag: CameraTag) {
        self.id = id
        self.date = date
        self.latitude = latitude
        self.longitude = longitude
        self.tag = tag
    }

    public func metres(to other: Shot) -> Double? {
        guard let latitude, let longitude, let lat = other.latitude, let lon = other.longitude else { return nil }
        let north = (lat - latitude) * 111_195
        let east = Angle.wrapped((lon - longitude).radians).degrees * 111_195 * cos(((lat + latitude) / 2).radians)
        return (north * north + east * east).squareRoot()
    }
}

/// One place where someone stood and took several photos.
public struct Spot: Identifiable, Sendable, Hashable {
    /// The first photo's ID.
    public var id: String { shots[0].id }
    /// Sorted by date.
    public var shots: [Shot]

    public init(shots: [Shot]) { self.shots = shots }

    /// The share of the horizon that the photos cover, from 0 to 1.
    public var coverage: Double {
        let bins = 360
        var seen = [Bool](repeating: false, count: bins)
        for shot in shots {
            let half = Int((shot.tag.fieldOfView.horizontal / 2).degrees)
            let middle = Int(shot.tag.pose.heading.degrees.rounded())
            for degree in (middle - half)..<(middle + half) { seen[((degree % bins) + bins) % bins] = true }
        }
        return Double(seen.count(where: \.self)) / Double(bins)
    }
}

/// Finds the places in an event where someone stood still and looked around.
public struct SpotFinder: Sendable {
    /// Phone GPS is often 5 to 10 metres off, so a tighter limit would split one place into several.
    public var maxDistance = 25.0
    public var maxGap: TimeInterval = 30 * 60
    public var minPhotos = 3
    /// Below this the photos all look the same way, and there is nothing to turn towards.
    public var minCoverage = 0.22
    /// Photos looking down more steeply than this show a page or a plate, not the place.
    public var lowestPitch = -40.0.radians
    /// Every photo is a texture in memory.
    public var maxPhotos = 40

    public init() {}

    public func spots(in shots: [Shot]) -> [Spot] {
        var groups: [[Shot]] = []
        for shot in shots.sorted(by: { ($0.date, $0.id) < ($1.date, $1.id) }) where shot.tag.pose.pitch >= lowestPitch {
            if let last = groups.last?.last, let first = groups.last?.first,
               shot.date.timeIntervalSince(last.date) <= maxGap,
               // Measured from the first photo, or a slow walk would never end the group.
               (shot.metres(to: first) ?? 0) <= maxDistance {
                groups[groups.count - 1].append(shot)
            } else {
                groups.append([shot])
            }
        }
        return groups.map { Spot(shots: thinned($0)) }.filter(isWorthStandingIn)
    }

    /// The spot with only the photos that matched another one, or `nil` when too little is left of it.
    ///
    /// Two photos taken a few steps apart can carry the same place and time and still show different rooms.
    public func confirmed(_ spot: Spot, matched: [Bool]) -> Spot? {
        let shots = zip(spot.shots, matched).filter(\.1).map(\.0)
        let rest = Spot(shots: shots)
        return isWorthStandingIn(rest) ? rest : nil
    }

    private func isWorthStandingIn(_ spot: Spot) -> Bool {
        spot.shots.count >= minPhotos && spot.coverage >= minCoverage
    }

    /// Drops photos that show almost the same view, as bursts do, then keeps an even selection.
    private func thinned(_ shots: [Shot]) -> [Shot] {
        var kept: [Shot] = []
        for shot in shots where !kept.contains(where: { $0.tag.isNearlySameView(as: shot.tag) }) { kept.append(shot) }
        guard kept.count > maxPhotos else { return kept }
        return (0..<maxPhotos).map { kept[$0 * kept.count / maxPhotos] }
    }
}

extension CameraTag {
    func isNearlySameView(as other: CameraTag) -> Bool {
        let ratio = fieldOfView.tangents.x / other.fieldOfView.tangents.x
        return pose.angle(to: other.pose) < 2.5.radians && (0.9...1.1).contains(ratio)
    }
}
