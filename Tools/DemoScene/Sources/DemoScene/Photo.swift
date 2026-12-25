import CoreGraphics
import Foundation
import ImageIO
import simd
import UniformTypeIdentifiers
import VantageKit

/// The same numbers on every run.
struct Random: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func normal(_ deviation: Double) -> Double {
        let u = Double.random(in: 1e-9..<1, using: &self), v = Double.random(in: 0..<1, using: &self)
        return deviation * (-2 * log(u)).squareRoot() * cos(2 * .pi * v)
    }
}

/// One rendered photo with what its camera would have written into the file.
struct Photo {
    var image: CGImage
    /// Where the camera really pointed.
    var truth: ViewPose
    /// What the compass and accelerometer said.
    var reading: ViewPose
    var focalLength35mm: Double
    var date: Date
    var latitude: Double
    var longitude: Double

    /// A HEIC with the tags an iPhone writes, including gravity in Apple's own dictionary.
    func write(to url: URL, timeZone: TimeZone) throws {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = timeZone
        day.dateFormat = "yyyy:MM:dd HH:mm:ss"
        let offset = timeZone.secondsFromGMT(for: date)
        let zone = String(format: "%@%02d:%02d", offset < 0 ? "-" : "+", abs(offset) / 3600, abs(offset) / 60 % 60)
        // The world's up, seen from the camera; gravity is the opposite. Portrait: x right, y to the top.
        let up = reading.rotation.inverse.act(SIMD3(0, 1, 0))
        let isPortrait = image.height > image.width
        // Held sideways, the phone's right edge is at the top.
        let gravity = isPortrait ? [-up.x, -up.y, -up.z] : [-up.y, up.x, -up.z]
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.86,
            // The pixels are already upright, as in an exported photo.
            kCGImagePropertyOrientation: 1,
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifFocalLenIn35mmFilm: Int(focalLength35mm), // A whole number, or it is dropped.
                kCGImagePropertyExifDateTimeOriginal: day.string(from: date),
                kCGImagePropertyExifDateTimeDigitized: day.string(from: date),
                kCGImagePropertyExifOffsetTimeOriginal: zone,
                kCGImagePropertyExifOffsetTimeDigitized: zone,
            ] as [CFString: Any],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: abs(latitude), kCGImagePropertyGPSLatitudeRef: latitude < 0 ? "S" : "N",
                kCGImagePropertyGPSLongitude: abs(longitude), kCGImagePropertyGPSLongitudeRef: longitude < 0 ? "W" : "E",
                kCGImagePropertyGPSImgDirection: (reading.heading.degrees + 360).truncatingRemainder(dividingBy: 360),
                kCGImagePropertyGPSImgDirectionRef: "T",
            ] as [CFString: Any],
            kCGImagePropertyMakerAppleDictionary: ["8": gravity] as [String: Any],
        ]
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}

/// How wrong the sensors are. These are assumptions, not measurements of a real phone.
struct SensorNoise {
    /// Shared by every photo taken at a place, as from a car or a railing nearby.
    var headingBias = 5.0
    var heading = 8.0
    var tilt = 0.5

    func reading(of truth: ViewPose, bias: Double, using random: inout Random) -> ViewPose {
        ViewPose(heading: truth.heading + bias + random.normal(heading).radians,
                 pitch: truth.pitch + random.normal(tilt).radians, roll: truth.roll + random.normal(tilt).radians)
    }
}
