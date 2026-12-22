import CoreLocation
import MemoryCore
import Photos
import Vision

/// Embeds photos, caches the results and groups them into events, all off the main actor.
actor LibraryIndexer {
    private enum Embedding: Sendable {
        case vector([Float])
        /// The picture loaded but Vision has nothing to say about it.
        case unusable
        /// Offline, or Vision is unavailable (as in the Simulator). Tried again next time.
        case failed
    }

    private var cache: EmbeddingCache?
    private var places: PlaceCache?

    /// Groups the library using only what is already cached. Fast enough to run at launch.
    func loadEvents() -> [MemoryEvent] {
        EventBuilder().events(from: Self.fetchLibrary().map(\.item), vectors: loadCache().vectors, places: loadPlaces())
    }

    /// Embeds new and edited photos, four at a time, and returns how many there were.
    func indexNewPhotos(progress: @Sendable (Double) async -> Void) async throws -> Int {
        let library = Self.fetchLibrary().map { (id: $0.item.id, modified: $0.modified) }
        var cache = loadCache()
        cache.prune(keeping: Set(library.map(\.id)))
        let stale = cache.staleIDs(in: library)
        guard !stale.isEmpty else {
            self.cache = cache
            return 0
        }

        let modified = Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0.modified) })
        var done = 0
        await progress(0)
        try await forEachConcurrently(stale, limit: 4) { id in
            await Self.embed(id)
        } receive: { id, result in
            switch result {
            case .vector(let vector): cache.store(vector, modified: modified[id]!, for: id)
            case .unusable: cache.store(nil, modified: modified[id]!, for: id)
            case .failed: break
            }
            done += 1
            if done.isMultiple(of: 50) { await progress(Double(done) / Double(stale.count)) }
            // Keep the work done so far if the app is closed during a long first run.
            if done.isMultiple(of: 500) { try cache.save(to: AppFiles.embeddings) }
        }
        self.cache = cache
        try cache.save(to: AppFiles.embeddings)
        return stale.count
    }

    /// Names events that have a location, newest first, and reports the retitled list as names arrive.
    ///
    /// The geocoder is rate limited, so this asks once per area, slowly, and stops at the first refusal.
    func lookUpPlaces(update: @Sendable ([MemoryEvent]) async -> Void) async {
        let geocoder = CLGeocoder()
        var places = loadPlaces()
        var found = 0
        for event in loadEvents() where places.name(for: event.items) == nil {
            guard let place = PlaceCache.location(of: event.items) else { continue }
            do {
                let location = CLLocation(latitude: place.latitude, longitude: place.longitude)
                let mark = try await geocoder.reverseGeocodeLocation(location).first
                let name = mark?.locality ?? mark?.name ?? mark?.administrativeArea ?? mark?.country
                places.setName(name ?? "", latitude: place.latitude, longitude: place.longitude)
            } catch let error as CLError where error.code == .geocodeFoundNoResult {
                places.setName("", latitude: place.latitude, longitude: place.longitude)
            } catch {
                break // Offline or over the limit. The rest is looked up next time.
            }
            found += 1
            self.places = places
            if found.isMultiple(of: 5) { await update(loadEvents()) }
            guard (try? await Task.sleep(for: .seconds(1.5))) != nil else { break }
        }
        guard found > 0 else { return }
        try? JSONEncoder().encode(places).write(to: AppFiles.places, options: .atomic)
        await update(loadEvents())
    }

    private func loadCache() -> EmbeddingCache {
        if let cache { return cache }
        let loaded = EmbeddingCache.load(from: AppFiles.embeddings)
        cache = loaded
        return loaded
    }

    private func loadPlaces() -> PlaceCache {
        if let places { return places }
        let loaded = (try? Data(contentsOf: AppFiles.places))
            .flatMap { try? JSONDecoder().decode(PlaceCache.self, from: $0) } ?? PlaceCache()
        places = loaded
        return loaded
    }

    private static func fetchLibrary() -> [(item: PhotoItem, modified: Date)] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        options.predicate = NSPredicate(format: "mediaType == %d || mediaType == %d",
                                        PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        var library: [(item: PhotoItem, modified: Date)] = []
        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
            let created = asset.creationDate ?? asset.modificationDate ?? .distantPast
            let place = asset.location?.coordinate
            let item = PhotoItem(id: asset.localIdentifier, date: created,
                                 latitude: place?.latitude, longitude: place?.longitude,
                                 isVideo: asset.mediaType == .video,
                                 isSpatial: asset.mediaSubtypes.contains(.spatialMedia))
            library.append((item, asset.modificationDate ?? created))
        }
        return library
    }

    private static func embed(_ id: String) async -> Embedding {
        guard let image = await PhotoLoader.image(id: id, side: PhotoLoader.thumbnailSide) else { return .failed }
        let request = VNGenerateImageFeaturePrintRequest()
        // Vectors from different revisions cannot be compared, so the revision is fixed.
        request.revision = VNGenerateImageFeaturePrintRequestRevision2
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            return .failed
        }
        guard let print = request.results?.first, print.elementType == .float else { return .unusable }
        return .vector(print.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self).prefix(print.elementCount)) })
    }
}
