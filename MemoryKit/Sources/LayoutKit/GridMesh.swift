import Foundation

/// The flat grid that the depth effect pushes into shape. Row 0 is the top of the photo.
public struct GridMesh: Sendable {
    /// Vertices along each side; at least 2.
    public let side: Int
    public let size: SIMD2<Float>

    public init(side: Int = 128, size: SIMD2<Float>) {
        self.side = max(2, side)
        self.size = size
    }

    public var vertexCount: Int { side * side }
    public var indexCount: Int { (side - 1) * (side - 1) * 6 }

    /// Two triangles per cell, counter-clockwise when seen from the front.
    public func indices() -> [UInt32] {
        var result: [UInt32] = []
        result.reserveCapacity(indexCount)
        for y in 0..<side - 1 {
            for x in 0..<side - 1 {
                let topLeft = UInt32(y * side + x), topRight = topLeft + 1
                let bottomLeft = topLeft + UInt32(side), bottomRight = bottomLeft + 1
                result += [topLeft, bottomLeft, topRight, topRight, bottomLeft, bottomRight]
            }
        }
        return result
    }

    /// Texture coordinates start at the bottom left, as RealityKit expects.
    public func textureCoordinates() -> [SIMD2<Float>] {
        forEachVertex { u, v in SIMD2(u, 1 - v) }
    }

    /// The CPU version of `Displace.metal`. `depth` is sampled from the top left in 0...1.
    public func displaced(depthScale: Float, depth: (_ u: Float, _ v: Float) -> Float)
        -> (positions: [SIMD3<Float>], normals: [SIMD3<Float>]) {
        let step = 1 / Float(side - 1)
        let positions = forEachVertex { u, v in
            SIMD3((u - 0.5) * size.x, (0.5 - v) * size.y, depth(u, v) * depthScale)
        }
        let normals = forEachVertex { u, v -> SIMD3<Float> in
            let u0 = max(u - step, 0), u1 = min(u + step, 1)
            let v0 = max(v - step, 0), v1 = min(v + step, 1)
            let dx = (depth(u1, v) - depth(u0, v)) * depthScale / ((u1 - u0) * size.x)
            let dy = (depth(u, v1) - depth(u, v0)) * depthScale / ((v1 - v0) * size.y)
            // v grows downwards while y grows upwards, which flips the sign of dy.
            return normalized(SIMD3(-dx, dy, 1))!
        }
        return (positions, normals)
    }

    private func forEachVertex<T>(_ make: (Float, Float) -> T) -> [T] {
        (0..<side).flatMap { y in
            (0..<side).map { x in make(Float(x) / Float(side - 1), Float(y) / Float(side - 1)) }
        }
    }
}
