import Foundation

/// Great-circle distance between two photos, or `nil` when either has no location.
public func kilometers(_ a: PhotoItem, _ b: PhotoItem) -> Double? {
    guard let lat1 = a.latitude, let lon1 = a.longitude,
          let lat2 = b.latitude, let lon2 = b.longitude else { return nil }
    let rad = Double.pi / 180
    let dLat = (lat2 - lat1) * rad
    let dLon = (lon2 - lon1) * rad
    let h = sin(dLat / 2) * sin(dLat / 2)
        + cos(lat1 * rad) * cos(lat2 * rad) * sin(dLon / 2) * sin(dLon / 2)
    return 2 * 6371.0088 * asin(min(1, h.squareRoot()))
}

/// Groups photos into events: split on time and place, merge similar neighbours, absorb tiny groups.
public struct EventClusterer: Sendable {
    /// A longer pause than this starts a new group.
    public var maxGap: TimeInterval = 4 * 3600
    /// A longer jump than this starts a new group.
    public var maxJumpKm: Double = 50
    /// Neighbouring groups further apart in time than this are never merged.
    public var mergeWindow: TimeInterval = 24 * 3600
    /// How close two groups' average vectors must be to merge. Tune this on a labelled sample.
    public var mergeDistance: Float = 0.6
    /// Groups smaller than this are folded into a neighbour.
    public var minGroupSize = 3
    /// A tiny group stays on its own when its nearest neighbour is further away in time than this.
    public var absorbWindow: TimeInterval = 24 * 3600

    public init() {}

    /// Runs all three passes. Without vectors the merge pass does nothing.
    public func cluster(_ items: [PhotoItem], vectors: [String: [Float]] = [:]) -> [[PhotoItem]] {
        absorbTinyGroups(mergeSimilar(splitByTimeAndPlace(items), vectors: vectors))
    }

    public func splitByTimeAndPlace(_ items: [PhotoItem]) -> [[PhotoItem]] {
        // Ties are broken by ID so the result does not depend on the input order.
        let sorted = items.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
        var groups: [[PhotoItem]] = []
        var current: [PhotoItem] = []
        var lastLocated: PhotoItem?
        for item in sorted {
            if let last = current.last, shouldSplit(last, item, lastLocated: lastLocated) {
                groups.append(current)
                current = []
                lastLocated = nil
            }
            current.append(item)
            if item.latitude != nil, item.longitude != nil { lastLocated = item }
        }
        if !current.isEmpty { groups.append(current) }
        return groups
    }

    /// `lastLocated` is the latest photo in the group that has a location, so one photo
    /// without GPS data in between does not hide a long jump.
    func shouldSplit(_ a: PhotoItem, _ b: PhotoItem, lastLocated: PhotoItem? = nil) -> Bool {
        if b.date.timeIntervalSince(a.date) > maxGap { return true }
        if let km = kilometers(lastLocated ?? a, b), km > maxJumpKm { return true }
        return false
    }

    /// Joins neighbouring groups that are close in time, place and appearance,
    /// such as one trip split by a night's sleep.
    public func mergeSimilar(_ groups: [[PhotoItem]], vectors: [String: [Float]]) -> [[PhotoItem]] {
        var result: [(items: [PhotoItem], mean: [Float]?)] = []
        for group in groups where !group.isEmpty {
            let mean = FeatureVector.mean(group.compactMap { vectors[$0.id] })
            if let previous = result.last, let a = previous.mean, let b = mean,
               gap(previous.items, group) < mergeWindow,
               !isFarApart(previous.items, group),
               FeatureVector.distance(a, b) < mergeDistance {
                let joined = previous.items + group
                result[result.count - 1] = (joined, FeatureVector.mean(joined.compactMap { vectors[$0.id] }))
            } else {
                result.append((group, mean))
            }
        }
        return result.map(\.items)
    }

    /// Folds groups below `minGroupSize` into whichever neighbour is nearer in time.
    public func absorbTinyGroups(_ groups: [[PhotoItem]]) -> [[PhotoItem]] {
        var result = groups.filter { !$0.isEmpty }
        var i = 0
        while i < result.count {
            guard result[i].count < minGroupSize else { i += 1; continue }
            let before = i > 0 ? gap(result[i - 1], result[i]) : .infinity
            let after = i + 1 < result.count ? gap(result[i], result[i + 1]) : .infinity
            guard min(before, after) <= absorbWindow else { i += 1; continue }
            if before <= after {
                result[i - 1] += result[i]
                result.remove(at: i)
            } else {
                // The joined group may still be tiny, so look at index i again.
                result[i] += result[i + 1]
                result.remove(at: i + 1)
            }
        }
        return result
    }

    private func gap(_ a: [PhotoItem], _ b: [PhotoItem]) -> TimeInterval {
        guard let end = a.last?.date, let start = b.first?.date else { return .infinity }
        return start.timeIntervalSince(end)
    }

    private func isFarApart(_ a: [PhotoItem], _ b: [PhotoItem]) -> Bool {
        guard let last = a.last(where: { $0.latitude != nil }),
              let first = b.first(where: { $0.latitude != nil }),
              let km = kilometers(last, first) else { return false }
        return km > maxJumpKm
    }
}
