import Foundation

func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}

func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { (a * b).sum() }

func normalized(_ v: SIMD3<Float>) -> SIMD3<Float>? {
    let length = dot(v, v).squareRoot()
    return length > 1e-5 ? v / length : nil
}

/// Where a card goes and how it is turned. Metres, y up; the card's picture faces `forward`.
public struct CardPose: Sendable, Equatable {
    public var position: SIMD3<Float>
    /// The card's local x, y and z axes: always unit length, at right angles, and right-handed.
    public let right: SIMD3<Float>
    public let up: SIMD3<Float>
    public let forward: SIMD3<Float>

    /// An upright card turned by `yaw` radians around the vertical axis.
    public init(position: SIMD3<Float>, yaw: Float = 0) {
        self.position = position
        right = SIMD3(cos(yaw), 0, -sin(yaw))
        up = SIMD3(0, 1, 0)
        forward = SIMD3(sin(yaw), 0, cos(yaw))
    }

    /// A card facing `forward` with its top as close to `up` as possible.
    /// Returns `nil` when the two directions are parallel or have no length.
    public init?(position: SIMD3<Float>, forward: SIMD3<Float>, up: SIMD3<Float>) {
        guard let forward = normalized(forward), let right = normalized(cross(up, forward)) else { return nil }
        self.position = position
        self.right = right
        self.forward = forward
        self.up = cross(forward, right)
    }

    /// Radians around the vertical axis.
    public var yaw: Float { atan2(forward.x, forward.z) }
}
