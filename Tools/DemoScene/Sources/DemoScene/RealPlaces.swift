import CoreGraphics
import Foundation
import ImageIO
import simd
import VantageKit

/// Cuts photos out of real 360 degree photographs from Poly Haven (CC0), tagged like photos from a phone.
///
/// The pictures are real; the compass errors are simulated. All photos of a place share one exact viewpoint,
/// which makes them easier to line up than photos from a hand.
struct RealPlaces {
    struct Place {
        /// Poly Haven's name for the photograph.
        var name: String
        var event: String
        var latitude: Double, longitude: Double
        var date: TimeInterval
        var timeZone: String
        /// Where the first photo looks, in degrees from the sun.
        var ahead = 0.0
    }

    // Places, dates and times are the ones Poly Haven lists.
    static let places = [
        Place(name: "venetian_crossroads", event: "venice", latitude: 45.4312, longitude: 12.3571, date: 1_509_704_040, timeZone: "Europe/Rome"),
        Place(name: "san_giuseppe_bridge", event: "venice", latitude: 45.4305, longitude: 12.357, date: 1_509_704_880, timeZone: "Europe/Rome", ahead: -95),
        Place(name: "venice_sunset", event: "venice", latitude: 45.4303, longitude: 12.3541, date: 1_509_724_140, timeZone: "Europe/Rome"),
        Place(name: "quattro_canti", event: "palermo", latitude: 38.115725, longitude: 13.361368, date: 1_569_821_640, timeZone: "Europe/Rome"),
        Place(name: "ulmer_muenster", event: "ulm", latitude: 48.398397, longitude: 9.990969, date: 1_600_171_080, timeZone: "Europe/Berlin", ahead: -148),
        Place(name: "tears_of_steel_bridge", event: "amsterdam", latitude: 52.361782, longitude: 4.896059, date: 1_477_909_620, timeZone: "Europe/Amsterdam", ahead: -150),
    ]

    /// Heading from the first photo, pitch, portrait: once around, then the ground, then up.
    private static let views: [(Double, Double, Bool)] = [
        (0, 8, false), (-51, 8, false), (51, 8, false), (103, 8, false), (154, 8, false), (-154, 8, false), (-103, 8, false),
        (0, -28, false), (60, -28, false), (120, -28, false), (180, -28, false), (-120, -28, false), (-60, -28, false),
        (4, 46, true), (-46, 42, false), (50, 42, false),
    ]

    /// Where each photo really looks and what the simulated phone says about it. The same every time.
    private static func aims(_ place: Place, seed: UInt64) -> [(truth: ViewPose, reading: ViewPose)] {
        let sun = Sun.pose(at: Date(timeIntervalSince1970: place.date), latitude: place.latitude, longitude: place.longitude)
        var random = Random(state: seed)
        let noise = SensorNoise(), bias = random.normal(noise.headingBias).radians
        return views.map { view in
            let truth = ViewPose(heading: Angle.wrapped(sun.heading + (place.ahead + view.0).radians), pitch: view.1.radians,
                                 roll: random.normal(1.2).radians)
            return (truth, noise.reading(of: truth, bias: bias, using: &random))
        }
    }

    /// Measures how well the photos written by `write` line up, since the right answer is known.
    func check(_ folder: URL) async throws {
        var before: [Double] = [], after: [Double] = [], lean: [Double] = []
        for (seed, place) in Self.places.enumerated() {
            let aims = Self.aims(place, seed: UInt64(seed + 11))
            var views: [Aligner.View] = [], truths: [ViewPose] = []
            for index in aims.indices {
                let file = folder.appending(path: "\(place.event)/\(place.name)-\(String(format: "%02d", index + 1)).heic")
                guard let data = try? Data(contentsOf: file), let tag = CameraTag(imageData: data),
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                          kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1024,
                          kCGImageSourceCreateThumbnailWithTransform: true,
                      ] as CFDictionary), let picture = Picture(image, maxSide: 256) else { continue }
                views.append(.init(tag: tag, picture: picture))
                truths.append(aims[index].truth)
            }
            guard !views.isEmpty else { continue }
            let started = ContinuousClock.now
            let result = await Aligner().align(views)
            let time = (ContinuousClock.now - started) / .seconds(1)
            let old = Evaluation.neighbourErrors(views.map(\.tag.pose), truths, views)
            let new = Evaluation.neighbourErrors(result.poses, truths, views)
            print("\(place.name): \(result.matched.count { $0 }) of \(views.count) lined up, neighbours off by \(format(median(old))) -> \(format(median(new))) degrees, worst \(format(new.max() ?? 0)), \(format(time)) s")
            before += old; after += new
            lean += zip(result.poses, truths).map { acos(min(simd_dot($0.rotation.inverse.act([0, 1, 0]), $1.rotation.inverse.act([0, 1, 0])), 1)).degrees }
        }
        print("Leaning away from upright: median \(format(median(lean))), 90th percentile \(format(quantile(lean, 0.9))) degrees")
        print("All overlapping pairs (\(after.count)): median \(format(median(before))) -> \(format(median(after))), 90th percentile \(format(quantile(before, 0.9))) -> \(format(quantile(after, 0.9))) degrees")
    }

    /// `sources` holds `<name>.exr`, the 16K original, and `<name>.jpg`, Poly Haven's own version with finished colours.
    func write(from sources: URL, to folder: URL) throws {
        for (seed, place) in Self.places.enumerated() {
            let file = sources.appending(path: "\(place.name).exr")
            guard FileManager.default.fileExists(atPath: file.path) else { print("Skipped \(place.name): no file"); continue }
            try autoreleasepool {
                let sphere = try Sphere(original: file, finished: sources.appending(path: "\(place.name).jpg"))
                try write(place, sphere, seed: UInt64(seed + 11), to: folder.appending(path: place.event))
            }
        }
    }

    private func write(_ place: Place, _ sphere: Sphere, seed: UInt64, to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let start = Date(timeIntervalSince1970: place.date), zone = TimeZone(identifier: place.timeZone)!
        // The photograph does not say where north is. The sun in it does.
        let sun = Sun.pose(at: start, latitude: place.latitude, longitude: place.longitude), seen = sphere.sun
        let north = sun.heading - seen.heading
        print("\(place.name): sun \(Int(sun.heading.degrees.rounded()))°, height \(String(format: "%.1f° by the clock, %.1f° in the picture", sun.pitch.degrees, seen.pitch.degrees))")
        for (index, (view, aim)) in zip(Self.views, Self.aims(place, seed: seed)).enumerated() {
            let truth = aim.truth
            let size = view.2 ? (w: 3024, h: 4032) : (w: 4032, h: 3024)
            let field = FieldOfView(focalLength35mm: 24, width: Double(size.w), height: Double(size.h))!
            let image = sphere.photo(truth, turned: north, field, width: size.w, height: size.h)
            let photo = Photo(image: image, truth: truth, reading: aim.reading,
                              focalLength35mm: 24, date: start.addingTimeInterval(Double(index) * 12),
                              latitude: place.latitude, longitude: place.longitude)
            try photo.write(to: folder.appending(path: "\(place.name)-\(String(format: "%02d", index + 1)).heic"), timeZone: zone)
        }
    }
}

/// A 360 degree photograph that can be looked at in any direction.
///
/// Poly Haven publishes finished colours only at 8K. Those are kept, and the finer detail comes from the 16K original.
private final class Sphere {
    private let width: Int, height: Int
    private let original: UnsafeMutablePointer<SIMD4<Float16>>
    private let finished: UnsafeMutablePointer<SIMD4<Float16>>
    /// How bright each point of the original is in finished colours, and the same at the size of `finished`.
    private var curve: [Float] = []
    private var coarse: [Float] = []
    private(set) var sun = ViewPose(heading: 0)

    private static let steps = 2048, stops: (low: Float, high: Float) = (-14, 10)

    init(original: URL, finished: URL) throws {
        func load(_ url: URL) throws -> CGImage {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldAllowFloat: true] as CFDictionary)
            else { throw CocoaError(.fileReadCorruptFile) }
            return image
        }
        let image = try load(original), small = try load(finished)
        width = image.width; height = image.height
        self.original = Self.draw(image, width, height)
        self.finished = Self.draw(small, width / 2, height / 2)
        fitCurve()
        findSun()
    }

    deinit { original.deallocate(); finished.deallocate() }

    private static func draw(_ image: CGImage, _ width: Int, _ height: Int) -> UnsafeMutablePointer<SIMD4<Float16>> {
        let pixels = UnsafeMutablePointer<SIMD4<Float16>>.allocate(capacity: width * height)
        pixels.initialize(repeating: .zero, count: width * height)
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
        let context = CGContext(data: pixels, width: width, height: height, bitsPerComponent: 16, bytesPerRow: width * 8,
                                space: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!, bitmapInfo: info)!
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return pixels
    }

    private static func brightness(_ colour: SIMD4<Float16>) -> Float {
        0.2126 * Float(colour.x) + 0.7152 * Float(colour.y) + 0.0722 * Float(colour.z)
    }

    private static func step(_ value: Float) -> Float {
        min(max((log2(max(value, 1e-6)) - stops.low) / (stops.high - stops.low), 0), 1) * Float(steps - 1)
    }

    private func finishedBrightness(_ light: Float) -> Float {
        let position = Self.step(light), bin = min(Int(position), Self.steps - 2), part = position - Float(bin)
        return curve[bin] * (1 - part) + curve[bin + 1] * part
    }

    private func fitCurve() {
        let w = width / 2, h = height / 2
        var sums = [Float](repeating: 0, count: Self.steps), counts = sums
        coarse = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let i = 2 * y * width + 2 * x
                let light = (Self.brightness(original[i]) + Self.brightness(original[i + 1])
                    + Self.brightness(original[i + width]) + Self.brightness(original[i + width + 1])) / 4
                coarse[y * w + x] = light
                let bin = Int(Self.step(light))
                sums[bin] += Self.brightness(finished[y * w + x]); counts[bin] += 1
            }
        }
        // Rising all the way, with rare values taken from their neighbours.
        curve = [Float](repeating: 0, count: Self.steps)
        var last: Float = 0.0005
        for bin in 0..<Self.steps {
            let near = max(bin - 12, 0)...min(bin + 12, Self.steps - 1), count = counts[near].reduce(0, +)
            if count >= 400 { last = max(last, sums[near].reduce(0, +) / count) }
            curve[bin] = last
        }
        for i in coarse.indices { coarse[i] = finishedBrightness(coarse[i]) }
    }

    private func findSun() {
        // The middle of the brightest light, in blocks so one hot pixel does not count.
        let block = width / 1024
        var best: Float = 0
        for y in 0..<(height / block) {
            for x in 0..<(width / block) {
                var sum: Float = 0
                for v in 0..<block { for u in 0..<block { let p = original[(y * block + v) * width + x * block + u]; sum += Float(p.x) + Float(p.y) + Float(p.z) } }
                if sum > best {
                    best = sum
                    sun = ViewPose(heading: (Double(x) + 0.5) * Double(block) / Double(width) * 2 * .pi - .pi,
                                   pitch: .pi / 2 - (Double(y) + 0.5) * Double(block) / Double(height) * .pi)
                }
            }
        }
    }

    func photo(_ pose: ViewPose, turned north: Double, _ field: FieldOfView, width w: Int, height h: Int) -> CGImage {
        let rotation = pose.rotation, tangents = field.tangents, srgb = (0...4096).map { i -> UInt8 in
            let v = Float(i) / 4096
            return UInt8((v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055) * 255 + 0.5)
        }
        let bytes = UnsafeMutablePointer<UInt8>.allocate(capacity: w * h * 4)
        defer { bytes.deallocate() }
        nonisolated(unsafe) let output = bytes, sphere = self
        DispatchQueue.concurrentPerform(iterations: h) { y in
            for x in 0..<w {
                let ray = rotation.act(simd_normalize(SIMD3((2 * (Double(x) + 0.5) / Double(w) - 1) * tangents.x,
                                                            (1 - 2 * (Double(y) + 0.5) / Double(h)) * tangents.y, -1)))
                let heading = Angle.wrapped(atan2(ray.x, -ray.z) - north)
                let colour = sphere.colour(u: heading / (2 * .pi) + 0.5, v: 0.5 - asin(min(max(ray.y, -1), 1)) / .pi)
                for channel in 0..<3 {
                    output[(y * w + x) * 4 + channel] = srgb[Int(min(max(colour[channel], 0), 1) * 4096)]
                }
                output[(y * w + x) * 4 + 3] = 255
            }
        }
        return CGContext(data: bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
    }

    private func colour(u: Double, v: Double) -> SIMD4<Float> {
        let base = Self.sample(u, v, width / 2, height / 2) { SIMD4<Float>(self.finished[$0]) }
        let soft = Self.sample(u, v, width / 2, height / 2) { SIMD4(repeating: self.coarse[$0]) }.x
        let fine = Self.sample(u, v, width, height) { SIMD4(repeating: Self.brightness(self.original[$0])) }.x
        return base * min(max(finishedBrightness(fine) / soft, 0.5), 2)
    }

    private static func sample(_ u: Double, _ v: Double, _ width: Int, _ height: Int, _ pixel: (Int) -> SIMD4<Float>) -> SIMD4<Float> {
        let x = u * Double(width) - 0.5, y = min(max(v * Double(height) - 0.5, 0), Double(height - 1))
        let left = Int(x.rounded(.down)), top = Int(y), a = Float(x - Double(left)), b = Float(y - Double(top))
        func at(_ x: Int, _ y: Int) -> SIMD4<Float> { pixel(min(y, height - 1) * width + (x % width + width) % width) }
        return (at(left, top) * (1 - a) + at(left + 1, top) * a) * (1 - b) + (at(left, top + 1) * (1 - a) + at(left + 1, top + 1) * a) * b
    }
}
