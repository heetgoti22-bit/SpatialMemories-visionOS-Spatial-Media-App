import Foundation

/// A real wall or table found by plane detection.
public struct Surface: Sendable, Equatable {
    public enum Kind: Sendable { case wall, table }

    public let kind: Kind
    public let center: SIMD3<Float>
    /// Points into the room: away from the wall, or up from the table.
    public let normal: SIMD3<Float>
    /// The directions along which `extent` is measured.
    public let axisX: SIMD3<Float>
    public let axisY: SIMD3<Float>
    /// Full width and height in metres.
    public let extent: SIMD2<Float>

    /// `viewer` is any point on the visible side. A normal that points the other way is flipped,
    /// so it does not matter which side of the plane the sensor reported.
    /// Returns `nil` when an axis has no length.
    public init?(kind: Kind, center: SIMD3<Float>, axisX: SIMD3<Float>, axisY: SIMD3<Float>,
                 extent: SIMD2<Float>, viewer: SIMD3<Float>) {
        guard let x = normalized(axisX), let y = normalized(axisY), let n = normalized(cross(x, y)) else { return nil }
        self.kind = kind
        self.center = center
        self.axisX = x
        self.axisY = y
        self.extent = extent
        normal = dot(viewer - center, n) < 0 ? -n : n
    }

    /// The nearest point on the surface, kept inside its edges.
    public func closestPoint(to point: SIMD3<Float>) -> SIMD3<Float> {
        let offset = point - center
        let x = min(max(dot(offset, axisX), -extent.x / 2), extent.x / 2)
        let y = min(max(dot(offset, axisY), -extent.y / 2), extent.y / 2)
        return center + axisX * x + axisY * y
    }

    /// A card lying flat against this surface. On a table its top edge points away from `viewer`.
    public func cardPose(at point: SIMD3<Float>, gap: Float = 0.01,
                         viewer: SIMD3<Float> = SIMD3(0, 1.4, 0)) -> CardPose? {
        let position = point + normal * gap
        switch kind {
        case .wall:
            return CardPose(position: position, forward: normal, up: SIMD3(0, 1, 0))
        case .table:
            var away = point - viewer
            away.y = 0
            return CardPose(position: position, forward: normal, up: away)
                // The viewer is exactly above the card, so any direction will do.
                ?? CardPose(position: position, forward: normal, up: axisY)
        }
    }

    /// A wall in front of the user, for when no real one has been found.
    public static func virtualWall(distance: Float = 2, height: Float = 1.4) -> Surface {
        Surface(kind: .wall, center: SIMD3(0, height, -distance), axisX: SIMD3(1, 0, 0), axisY: SIMD3(0, 1, 0),
                extent: SIMD2(3, 2), viewer: SIMD3(0, height, 0))!
    }
}

/// Finds where a dropped card should stick.
public struct SurfaceSnapper: Sendable {
    /// A card dropped further away than this from every surface stays unpinned.
    public var maxDistance: Float = 0.3
    public var gap: Float = 0.01

    public init() {}

    public func snap(_ point: SIMD3<Float>, to surfaces: [Surface],
                     viewer: SIMD3<Float> = SIMD3(0, 1.4, 0)) -> CardPose? {
        let nearest = surfaces
            .map { surface -> (surface: Surface, point: SIMD3<Float>, distance: Float) in
                let target = surface.closestPoint(to: point)
                let offset = target - point
                return (surface, target, dot(offset, offset).squareRoot())
            }
            .min { $0.distance < $1.distance }
        guard let nearest, nearest.distance <= maxDistance else { return nil }
        return nearest.surface.cardPose(at: nearest.point, gap: gap, viewer: viewer)
    }
}
