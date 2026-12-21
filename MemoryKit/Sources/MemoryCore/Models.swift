import Foundation

/// One photo or video, described without any reference to PhotoKit.
public struct PhotoItem: Identifiable, Hashable, Sendable, Codable {
    /// `PHAsset.localIdentifier` in the app.
    public let id: String
    public let date: Date
    public let latitude: Double?
    public let longitude: Double?
    public let isVideo: Bool
    public let isSpatial: Bool

    public init(id: String, date: Date, latitude: Double? = nil, longitude: Double? = nil,
                isVideo: Bool = false, isSpatial: Bool = false) {
        self.id = id
        self.date = date
        self.latitude = latitude
        self.longitude = longitude
        self.isVideo = isVideo
        self.isSpatial = isSpatial
    }
}

/// A group of photos and videos that belong together.
public struct MemoryEvent: Identifiable, Hashable, Sendable {
    /// Derived from the first item, so the same event keeps its identity between launches.
    public let id: UUID
    /// Sorted by date and never empty.
    public var items: [PhotoItem]
    public var title: String
    /// The cover photo.
    public var keyItemID: PhotoItem.ID

    public init(id: UUID, items: [PhotoItem], title: String, keyItemID: PhotoItem.ID) {
        self.id = id
        self.items = items
        self.title = title
        self.keyItemID = keyItemID
    }

    public var videos: [PhotoItem] { items.filter(\.isVideo) }

    /// What VoiceOver reads for this event, for example "Lake Tahoe, 3 March 2025, 42 items".
    public var spokenLabel: String {
        "\(title), \(items.count) \(items.count == 1 ? "item" : "items")"
    }
}

/// Which items the browsing window shows.
public enum MediaFilter: String, CaseIterable, Identifiable, Sendable {
    case all, videos, spatial

    public var id: String { rawValue }

    public func matches(_ item: PhotoItem) -> Bool {
        switch self {
        case .all: true
        case .videos: item.isVideo
        case .spatial: item.isSpatial
        }
    }

    /// Keeps only matching items, and drops events that end up empty.
    public func apply(to events: [MemoryEvent]) -> [MemoryEvent] {
        guard self != .all else { return events }
        return events.compactMap { event in
            var filtered = event
            filtered.items = event.items.filter(matches)
            return filtered.items.isEmpty ? nil : filtered
        }
    }
}

extension UUID {
    /// A repeatable UUID for a string. This is an identity, not a security feature.
    init(stableFor string: String) {
        func fnv1a(_ seed: UInt64) -> UInt64 {
            string.utf8.reduce(seed) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        }
        let high = fnv1a(0xcbf2_9ce4_8422_2325)
        let low = fnv1a(0x9ae1_6a3b_2f90_404f)
        let b = [high, low].flatMap { word in (0..<8).map { UInt8(truncatingIfNeeded: word >> (56 - 8 * $0)) } }
        self.init(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                         b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}
