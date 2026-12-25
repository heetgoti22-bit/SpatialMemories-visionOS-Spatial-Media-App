import Foundation

/// Finds one offset per photo that agrees with measured differences between pairs of photos.
///
/// This is weighted least squares, solved again and again while measurements that disagree with the
/// rest lose their weight, so a few wrong matches cannot pull the whole picture apart.
struct OffsetSolver {
    struct Link {
        let from: Int
        let to: Int
        /// The offset of `to` minus the offset of `from`.
        let difference: Double
        let weight: Double
    }

    /// How strongly each offset is pulled towards zero, in the same units as the links' weights. Above 0.
    var priors: [Double]
    /// A link this far off counts half as much.
    var tolerance: Double

    func solve(_ links: [Link]) -> [Double] {
        let count = priors.count
        var offsets = [Double](repeating: 0, count: count)
        guard !links.isEmpty else { return offsets }
        // Starts forgiving and gets strict, so the first guess does not decide which links are believed.
        for round in 0..<24 {
            let limit = tolerance * max(1, 16 * pow(0.75, Double(round)))
            var matrix = [[Double]](repeating: [Double](repeating: 0, count: count), count: count)
            var right = [Double](repeating: 0, count: count)
            for i in 0..<count { matrix[i][i] = priors[i] }
            for link in links {
                let error = offsets[link.to] - offsets[link.from] - link.difference
                let weight = round == 0 ? link.weight : link.weight / (1 + (error / limit) * (error / limit))
                matrix[link.from][link.from] += weight
                matrix[link.to][link.to] += weight
                matrix[link.from][link.to] -= weight
                matrix[link.to][link.from] -= weight
                right[link.to] += weight * link.difference
                right[link.from] -= weight * link.difference
            }
            offsets = Self.solve(matrix, right)
        }
        return offsets
    }

    /// Cholesky. The matrix is always symmetric and positive, because every photo has a prior.
    private static func solve(_ matrix: [[Double]], _ right: [Double]) -> [Double] {
        let n = right.count
        var lower = [[Double]](repeating: [Double](repeating: 0, count: n), count: n)
        for i in 0..<n {
            for j in 0...i {
                var sum = matrix[i][j]
                for k in 0..<j { sum -= lower[i][k] * lower[j][k] }
                lower[i][j] = i == j ? sum.squareRoot() : sum / lower[j][j]
            }
        }
        var x = right
        for i in 0..<n {
            for k in 0..<i { x[i] -= lower[i][k] * x[k] }
            x[i] /= lower[i][i]
        }
        for i in (0..<n).reversed() {
            for k in i + 1..<max(n, i + 1) { x[i] -= lower[k][i] * x[k] }
            x[i] /= lower[i][i]
        }
        return x
    }
}
