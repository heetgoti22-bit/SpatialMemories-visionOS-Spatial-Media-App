import Foundation
import MemoryCore
import VantageKit

/// Finds the places in each event where the user stood and took photos in several directions.
actor SpotIndexer {
    /// `tag` is `nil` for photos that do not say which way they looked, so they are read only once.
    private struct Entry: Codable {
        var tag: CameraTag?
    }

    private var cache: [String: Entry]?

    func spots(in events: [MemoryEvent]) async -> [MemoryEvent.ID: [Spot]] {
        var cache = cache ?? Self.load()
        let candidates = events.map { event in (event, items: event.items.filter(Self.canHaveDirection)) }
            .filter { $0.items.count >= SpotFinder().minPhotos }
        let ids = candidates.flatMap(\.items).map(\.id).filter { cache[$0] == nil }
        try? await forEachConcurrently(ids, limit: 4) { id -> Entry? in
            // Never downloads: reading a direction is not worth fetching a library from iCloud.
            guard let data = await PhotoLoader.imageData(id: id, allowsDownload: false) else { return nil }
            return Entry(tag: CameraTag(imageData: data))
        } receive: { id, entry in
            cache[id] = entry
        }
        let known = Set(events.flatMap(\.items).map(\.id))
        cache = cache.filter { known.contains($0.key) }
        self.cache = cache
        if !ids.isEmpty { try? JSONEncoder().encode(cache).write(to: AppFiles.cameraTags, options: .atomic) }

        var result: [MemoryEvent.ID: [Spot]] = [:]
        for (event, items) in candidates {
            let shots = items.compactMap { item in
                cache[item.id]?.tag.map {
                    Shot(id: item.id, date: item.date, latitude: item.latitude, longitude: item.longitude, tag: $0)
                }
            }
            let spots = SpotFinder().spots(in: shots)
            if !spots.isEmpty { result[event.id] = spots }
        }
        return result
    }

    /// Phones only save a compass direction together with a place.
    private static func canHaveDirection(_ item: PhotoItem) -> Bool { !item.isVideo && item.latitude != nil }

    private static func load() -> [String: Entry] {
        (try? Data(contentsOf: AppFiles.cameraTags)).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }
}
