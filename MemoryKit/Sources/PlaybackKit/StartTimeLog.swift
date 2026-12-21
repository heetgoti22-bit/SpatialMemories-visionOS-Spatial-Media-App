/// Collects tap-to-first-frame times so the slow and the preloaded path can be compared.
public struct StartTimeLog: Sendable {
    public enum Mode: String, CaseIterable, Sendable {
        /// A new player for every tap: the "before" number.
        case naive
        /// Players prepared in advance: the "after" number.
        case preloaded
    }

    public private(set) var samples: [Mode: [Double]] = [:]

    public init() {}

    public mutating func record(milliseconds: Double, mode: Mode) {
        samples[mode, default: []].append(milliseconds)
    }

    public mutating func reset() { samples = [:] }

    public func count(_ mode: Mode) -> Int { samples[mode]?.count ?? 0 }

    public func median(_ mode: Mode) -> Double? {
        guard let sorted = samples[mode]?.sorted(), !sorted.isEmpty else { return nil }
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }
}
