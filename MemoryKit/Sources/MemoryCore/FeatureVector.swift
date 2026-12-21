/// Arithmetic on image feature vectors.
public enum FeatureVector {
    /// Euclidean distance. Vectors of different lengths cannot be compared and are infinitely far apart.
    public static func distance(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count else { return .infinity }
        var sum: Float = 0
        for i in a.indices {
            let d = a[i] - b[i]
            sum += d * d
        }
        return sum.squareRoot()
    }

    /// The average vector, or `nil` when there is nothing to average.
    /// Vectors whose length differs from the first one are ignored.
    public static func mean(_ vectors: [[Float]]) -> [Float]? {
        guard let first = vectors.first, !first.isEmpty else { return nil }
        var sum = [Float](repeating: 0, count: first.count)
        var used: Float = 0
        for vector in vectors where vector.count == sum.count {
            for i in sum.indices { sum[i] += vector[i] }
            used += 1
        }
        return sum.map { $0 / used }
    }
}
