import Foundation
import simd

/// Which way a camera pointed. Radians.
///
/// The world has y up and -z north, so a heading of 0 looks north and a quarter turn looks east.
public struct ViewPose: Sendable, Hashable, Codable {
    /// Clockwise from north, seen from above.
    public var heading: Double
    /// Above the horizon is positive.
    public var pitch: Double
    /// Anticlockwise turn of the camera, seen from behind it.
    public var roll: Double

    public init(heading: Double, pitch: Double = 0, roll: Double = 0) {
        self.heading = heading
        self.pitch = pitch
        self.roll = roll
    }

    /// Turns directions in the camera (x right, y up, -z forward) into directions in the world.
    public var rotation: simd_quatd {
        simd_quatd(angle: -heading, axis: SIMD3(0, 1, 0))
            * simd_quatd(angle: pitch, axis: SIMD3(1, 0, 0))
            * simd_quatd(angle: roll, axis: SIMD3(0, 0, 1))
    }

    public var forward: SIMD3<Double> { rotation.act(SIMD3(0, 0, -1)) }

    /// The angle between two viewing directions, ignoring roll.
    public func angle(to other: ViewPose) -> Double {
        acos(min(max(simd_dot(forward, other.forward), -1), 1))
    }
}

/// How much of the world a photo covers: the tangents of half its width and height.
public struct FieldOfView: Sendable, Hashable, Codable {
    public var tangents: SIMD2<Double>

    public init(tangents: SIMD2<Double>) { self.tangents = tangents }

    /// From the 35 mm equivalent focal length. Phone makers compare diagonals, and a 35 mm frame's is 43.27 mm.
    public init?(focalLength35mm: Double, width: Double, height: Double) {
        guard focalLength35mm > 0, width > 0, height > 0 else { return nil }
        let diagonal = (width * width + height * height).squareRoot()
        tangents = SIMD2(width, height) / diagonal * (43.27 / 2 / focalLength35mm)
    }

    /// Radians from the middle to a corner.
    public var cornerAngle: Double { atan(simd_length(tangents)) }

    /// Radians from the left edge to the right edge.
    public var horizontal: Double { 2 * atan(tangents.x) }
}

public enum Angle {
    /// The same angle between -π and π.
    public static func wrapped(_ angle: Double) -> Double { atan2(sin(angle), cos(angle)) }

    /// The average direction, or `nil` when the angles cancel out.
    public static func mean(_ angles: [Double]) -> Double? {
        let x = angles.reduce(0) { $0 + cos($1) }, y = angles.reduce(0) { $0 + sin($1) }
        guard (x * x + y * y).squareRoot() > 1e-6 else { return nil }
        return atan2(y, x)
    }
}

extension Double {
    public var degrees: Double { self * 180 / .pi }
    public var radians: Double { self * .pi / 180 }
}
