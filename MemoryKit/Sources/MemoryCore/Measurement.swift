import Foundation

/// Summary statistics for the measurements log.
public enum Statistics {
    /// `nil` when there are no samples.
    public static func median(_ samples: [Double]) -> Double? { percentile(0.5, of: samples) }

    /// Linear interpolation between the two nearest samples.
    public static func percentile(_ fraction: Double, of samples: [Double]) -> Double? {
        guard !samples.isEmpty else { return nil }
        let sorted = samples.sorted()
        let position = min(max(fraction, 0), 1) * Double(sorted.count - 1)
        let low = Int(position)
        let high = min(low + 1, sorted.count - 1)
        return sorted[low] + (sorted[high] - sorted[low]) * (position - Double(low))
    }
}

/// Text that is safe to put in one CSV cell.
public enum CSV {
    public static func row(_ cells: [String]) -> String {
        cells.map { cell in
            cell.contains { $0 == "," || $0 == "\"" || $0.isNewline }
                ? "\"" + cell.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : cell
        }.joined(separator: ",")
    }
}

/// The order in which one participant tries the designs.
public enum StudyPlan {
    /// Every possible order, handed out in turn, so no design always goes first or last.
    public static func order<Design>(of designs: [Design], participant: Int) -> [Design] {
        let all = permutations(designs)
        return all[((participant - 1) % all.count + all.count) % all.count]
    }

    private static func permutations<T>(_ items: [T]) -> [[T]] {
        guard items.count > 1 else { return [items] }
        return items.indices.flatMap { i -> [[T]] in
            var rest = items
            let first = rest.remove(at: i)
            return permutations(rest).map { [first] + $0 }
        }
    }
}
