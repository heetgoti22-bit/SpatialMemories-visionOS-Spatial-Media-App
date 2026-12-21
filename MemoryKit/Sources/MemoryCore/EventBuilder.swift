import Foundation

/// Turns groups of photos into titled events with a cover photo.
public struct EventBuilder: Sendable {
    public var clusterer: EventClusterer
    public var locale: Locale
    public var timeZone: TimeZone

    public init(clusterer: EventClusterer = .init(), locale: Locale = .current, timeZone: TimeZone = .current) {
        self.clusterer = clusterer
        self.locale = locale
        self.timeZone = timeZone
    }

    /// Newest event first.
    public func events(from items: [PhotoItem], vectors: [String: [Float]] = [:],
                       places: PlaceCache = .init()) -> [MemoryEvent] {
        clusterer.cluster(items, vectors: vectors).reversed().map { group in
            MemoryEvent(id: UUID(stableFor: group[0].id),
                        items: group,
                        title: title(for: group, place: places.name(for: group)),
                        keyItemID: Self.coverID(for: group, vectors: vectors))
        }
    }

    /// The photo closest to the group's average look. Stills win over videos.
    public static func coverID(for group: [PhotoItem], vectors: [String: [Float]]) -> String {
        let stills = group.filter { !$0.isVideo }
        let candidates = stills.isEmpty ? group : stills
        let known = candidates.compactMap { item in vectors[item.id].map { (id: item.id, vector: $0) } }
        guard let mean = FeatureVector.mean(known.map(\.vector)) else {
            return candidates[candidates.count / 2].id
        }
        return known.min {
            FeatureVector.distance($0.vector, mean) < FeatureVector.distance($1.vector, mean)
        }!.id
    }

    /// "Lake Tahoe, 1 – 3 Mar 2025", or only the dates when the place is unknown.
    public func title(for group: [PhotoItem], place: String?) -> String {
        guard let first = group.first?.date, let last = group.last?.date else { return place ?? "" }
        let formatter = DateIntervalFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        let dates = formatter.string(from: first, to: last)
        guard let place, !place.isEmpty else { return dates }
        return "\(place), \(dates)"
    }
}

/// Place names already looked up, keyed by a coarse grid cell so nearby events share one lookup.
public struct PlaceCache: Codable, Sendable, Equatable {
    private var names: [String: String] = [:]

    public init() {}

    /// The first photo in the group that has a location.
    public static func location(of group: [PhotoItem]) -> (latitude: Double, longitude: Double)? {
        for item in group {
            if let latitude = item.latitude, let longitude = item.longitude { return (latitude, longitude) }
        }
        return nil
    }

    /// Cells of 0.05 degrees, about 5 km north to south.
    static func key(_ latitude: Double, _ longitude: Double) -> String {
        "\(Int((latitude * 20).rounded())),\(Int((longitude * 20).rounded()))"
    }

    public func name(for group: [PhotoItem]) -> String? {
        guard let place = Self.location(of: group) else { return nil }
        return names[Self.key(place.latitude, place.longitude)]
    }

    public mutating func setName(_ name: String, latitude: Double, longitude: Double) {
        names[Self.key(latitude, longitude)] = name
    }
}
