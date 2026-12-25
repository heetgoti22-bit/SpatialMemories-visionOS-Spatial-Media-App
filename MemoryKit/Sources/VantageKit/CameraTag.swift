import Foundation
import ImageIO
import simd

/// What a photo file says about where its camera pointed.
public struct CameraTag: Sendable, Hashable, Codable {
    public var pose: ViewPose
    public var fieldOfView: FieldOfView
    /// The phone also recorded gravity, so pitch and roll are measured and not assumed level.
    public var hasGravity: Bool
    /// Seconds from UTC where the photo was taken, so a morning abroad stays a morning.
    public var utcOffset: Int?

    public init(pose: ViewPose, fieldOfView: FieldOfView, hasGravity: Bool, utcOffset: Int? = nil) {
        self.pose = pose
        self.fieldOfView = fieldOfView
        self.hasGravity = hasGravity
        self.utcOffset = utcOffset
    }

    /// Reads only the header of the file. `nil` for photos without a compass direction or lens, and for selfies.
    public init?(imageData: Data) {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(imageData as CFData, options),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any]
        else { return nil }
        self.init(properties: properties)
    }

    public init?(properties: [CFString: Any]) {
        let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        guard let heading = Self.number(gps[kCGImagePropertyGPSImgDirection]),
              let focal = Self.number(exif[kCGImagePropertyExifFocalLenIn35mmFilm]),
              var width = Self.number(properties[kCGImagePropertyPixelWidth]),
              var height = Self.number(properties[kCGImagePropertyPixelHeight]) else { return nil }
        // The selfie camera looks the other way from the compass direction.
        if let lens = exif[kCGImagePropertyExifLensModel] as? String, lens.contains("front") { return nil }

        let orientation = Self.number(properties[kCGImagePropertyOrientation]).map { Int($0) } ?? 1
        if orientation > 4 { swap(&width, &height) }
        guard let view = FieldOfView(focalLength35mm: focal, width: width, height: height) else { return nil }

        // iPhones store the accelerometer's x, y and z in g under key 8 of Apple's own dictionary.
        let apple = properties[kCGImagePropertyMakerAppleDictionary] as? [AnyHashable: Any] ?? [:]
        let gravity = (apple["8"] as? [Any])?.compactMap(Self.number)
        let tilt = gravity.flatMap { $0.count == 3 ? Self.tilt(gravity: SIMD3($0[0], $0[1], $0[2]), orientation: orientation) : nil }
        self.init(pose: ViewPose(heading: Angle.wrapped(heading.radians), pitch: tilt?.pitch ?? 0, roll: tilt?.roll ?? 0),
                  fieldOfView: view, hasGravity: tilt != nil,
                  utcOffset: (exif[kCGImagePropertyExifOffsetTimeOriginal] as? String).flatMap(Self.seconds(fromOffset:)))
    }

    /// Pitch and roll of the back camera. The phone's axes are x right, y to its top and z out of its screen.
    static func tilt(gravity: SIMD3<Double>, orientation: Int) -> (pitch: Double, roll: Double)? {
        // Far from 1 g the phone was being shaken or dropped.
        let length = simd_length(gravity)
        guard length > 0.7, length < 1.3 else { return nil }
        let up = -gravity / length
        let inScreen = SIMD2(up.x, up.y)

        // The phone's edge that is at the top of the upright picture.
        var top: SIMD2<Double> = switch orientation {
        case 1, 2: [1, 0]
        case 3, 4: [-1, 0]
        case 7, 8: [0, -1]
        default: [0, 1]
        }
        // Edited and shared copies are often saved already turned, so their tag no longer says how the phone was
        // held. Gravity does, except when the phone points almost straight up or down.
        if simd_length(inScreen) > 0.5 {
            top = abs(inScreen.x) > abs(inScreen.y) ? [inScreen.x.sign == .minus ? -1 : 1, 0]
                : [0, inScreen.y.sign == .minus ? -1 : 1]
        }
        let right = SIMD2(top.y, -top.x)
        return (asin(min(max(-up.z, -1), 1)), atan2(simd_dot(inScreen, right), simd_dot(inScreen, top)))
    }

    /// "+02:00" is 7200.
    static func seconds(fromOffset text: String) -> Int? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, abs(parts[0]) <= 14, (0..<60).contains(parts[1]) else { return nil }
        return (abs(parts[0]) * 3600 + parts[1] * 60) * (text.hasPrefix("-") ? -1 : 1)
    }

    private static func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
}
