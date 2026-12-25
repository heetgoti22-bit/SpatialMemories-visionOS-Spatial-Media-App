import CoreGraphics
import Foundation
import ImageIO
import simd
import UniformTypeIdentifiers
import VantageKit

/// Draws what the app would hang around the user as one flat 360 degree picture: once by compass alone, once aligned.
struct Panorama {
    func write(photosIn folder: URL, to output: URL) async throws {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { ["heic", "jpg", "jpeg"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var shots: [Shot] = [], images: [String: CGImage] = [:]
        for file in files {
            let data = try Data(contentsOf: file)
            guard let tag = CameraTag(imageData: data), let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let gps = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])?[kCGImagePropertyGPSDictionary] as? [CFString: Any],
                  let latitude = gps[kCGImagePropertyGPSLatitude] as? Double, let longitude = gps[kCGImagePropertyGPSLongitude] as? Double,
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1024] as CFDictionary)
            else { continue }
            let name = file.lastPathComponent
            images[name] = image
            // Only the order matters here, so the file's place in the folder stands in for its time.
            shots.append(Shot(id: name, date: Date(timeIntervalSince1970: Double(shots.count)), latitude: latitude, longitude: longitude, tag: tag))
        }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for (number, spot) in SpotFinder().spots(in: shots).enumerated() {
            let views = spot.shots.map { Aligner.View(tag: $0.tag, picture: Picture(images[$0.id]!)!) }
            let result = await Aligner().align(views)
            let sharp = spot.shots.map { Picture(images[$0.id]!, maxSide: 1024)! }
            let ones = views.map { _ in SIMD3<Float>.one }
            try save(draw(views, sharp, poses: views.map(\.tag.pose), gains: ones), to: output.appending(path: "spot\(number + 1)-compass.jpg"))
            try save(draw(views, sharp, poses: result.poses, gains: result.gains), to: output.appending(path: "spot\(number + 1)-aligned.jpg"))
            print("Spot \(number + 1): \(views.count) photos, \(result.matched.count { $0 }) lined up, \(result.links) matching pairs")
        }
    }

    private func draw(_ views: [Aligner.View], _ sharp: [Picture], poses: [ViewPose], gains: [SIMD3<Float>]) -> Picture {
        let base = Surroundings.map(of: views, poses: poses, gains: gains)
        let inverses = poses.map(\.rotation.inverse), middle = ViewPose(heading: poses[0].heading).heading
        // 60 degrees up and 40 down; the rest is only soft colour.
        let width = 2400, height = 667
        let pixels = (0..<width * height).map { i -> SIMD4<Float> in
            let pose = ViewPose(heading: middle + ((Double(i % width) + 0.5) / Double(width) - 0.5) * 2 * .pi,
                                pitch: (60 - (Double(i / width) + 0.5) / Double(height) * 100).radians)
            let u = Angle.wrapped(pose.heading) / (2 * .pi) + 0.5
            var colour = base.colour(u: u, v: 0.5 - pose.pitch / .pi)
            for index in views.indices {
                guard let point = views[index].tag.fieldOfView.project(inverses[index].act(pose.forward)) else { continue }
                let edge = min(point.x, 1 - point.x, point.y, 1 - point.y), t = Float(min(edge / 0.09, 1)), alpha = t * t * (3 - 2 * t)
                colour += (sharp[index].colour(u: point.x, v: point.y) * SIMD4(gains[index], 1) - colour) * alpha
            }
            return colour
        }
        return Picture(width: width, height: height, pixels: pixels)
    }

    private func save(_ picture: Picture, to url: URL) throws {
        var bytes = picture.pixels.flatMap { p in [p.x, p.y, p.z, 1].map { UInt8(min(max($0, 0), 1) * 255) } }
        let context = CGContext(data: &bytes, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: picture.width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}
