import Foundation
import simd

/// A piece of a sphere, seen from its centre, that shows a photo at the exact size of the real view.
///
/// The mesh is built around the photo's middle and faces +z, so turning and moving its entity is enough to place it.
public struct PatchMesh: Sendable {
    public let columns: Int
    public let rows: Int
    public let positions: [SIMD3<Float>]
    public let normals: [SIMD3<Float>]
    /// Texture coordinates start at the bottom left, as RealityKit expects.
    public let textureCoordinates: [SIMD2<Float>]
    public let indices: [UInt32]

    public init(fieldOfView: FieldOfView, radius: Float, columns: Int = 32, rows: Int = 32) {
        self.columns = max(columns, 1)
        self.rows = max(rows, 1)
        var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], coordinates: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        let half = SIMD2<Float>(fieldOfView.tangents)
        for row in 0...self.rows {
            for column in 0...self.columns {
                let u = Float(column) / Float(self.columns), v = Float(row) / Float(self.rows)
                let direction = simd_normalize(SIMD3((2 * u - 1) * half.x, (2 * v - 1) * half.y, -1))
                positions.append(direction * radius + SIMD3(0, 0, radius))
                normals.append(-direction)
                coordinates.append(SIMD2(u, v))
                if row < self.rows, column < self.columns {
                    let corner = UInt32(row * (self.columns + 1) + column), above = corner + UInt32(self.columns + 1)
                    indices += [corner, corner + 1, above, above, corner + 1, above + 1]
                }
            }
        }
        self.positions = positions
        self.normals = normals
        self.textureCoordinates = coordinates
        self.indices = indices
    }
}
