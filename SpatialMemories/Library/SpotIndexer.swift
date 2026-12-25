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
    /// Spots already checked, by the photos they were made of. Holds the photos that matched.
    private var checked: [[String]: Set<String>] = [:]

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
            var spots: [Spot] = []
            for spot in SpotFinder().spots(in: shots) {
                if let spot = await confirm(spot) { spots.append(spot) }
            }
            if !spots.isEmpty { result[event.id] = spots }
        }
        return result
    }

    /// A direction alone is a promise the photos may not keep, so a place is only offered when its photos really fit together.
    private func confirm(_ spot: Spot) async -> Spot? {
        let ids = spot.shots.map(\.id)
        if let known = checked[ids] { return SpotFinder().confirmed(spot, matched: ids.map(known.contains)) }
        var views: [Aligner.View] = [], used: [String] = []
        for shot in spot.shots {
            guard let image = await PhotoLoader.image(id: shot.id, side: PhotoLoader.thumbnailSide, mode: .aspectFit),
                  let picture = Picture(image) else { continue }
            views.append(.init(tag: shot.tag, picture: picture))
            used.append(shot.id)
        }
        let matched = await Aligner(polishRounds: 0).align(views).matched
        let result = Set(zip(used, matched).filter(\.1).map(\.0))
        // Photos that could not be loaded now may be there next time.
        if used.count == ids.count { checked[ids] = result }
        return SpotFinder().confirmed(spot, matched: ids.map(result.contains))
    }

    /// Phones only save a compass direction together with a place.
    private static func canHaveDirection(_ item: PhotoItem) -> Bool { !item.isVideo && item.latitude != nil }

    private static func load() -> [String: Entry] {
        (try? Data(contentsOf: AppFiles.cameraTags)).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }
}
