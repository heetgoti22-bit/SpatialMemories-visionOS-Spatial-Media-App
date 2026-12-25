import Foundation
import ImageIO
import simd
import Testing
import UniformTypeIdentifiers
@testable import VantageKit

private func close(_ a: Double, _ b: Double, _ tolerance: Double = 1e-6) -> Bool { abs(a - b) <= tolerance }

struct ViewPoseTests {
    @Test func headingsTurnClockwiseFromNorth() {
        #expect(simd_distance(ViewPose(heading: 0).forward, [0, 0, -1]) < 1e-9)
        #expect(simd_distance(ViewPose(heading: .pi / 2).forward, [1, 0, 0]) < 1e-9)
        #expect(simd_distance(ViewPose(heading: 1, pitch: .pi / 2).forward, [0, 1, 0]) < 1e-9)
    }

    @Test func anglesWrapAndAverageAcrossNorth() throws {
        #expect(close(Angle.wrapped(3 * .pi / 2), -.pi / 2))
        let mean = try #require(Angle.mean([350, 20].map(\.radians)))
        #expect(close(mean.degrees, 5, 1e-6))
        #expect(Angle.mean([0, .pi]) == nil)
        #expect(Angle.mean([]) == nil)
    }

    @Test func aPhoneCameraSeesAboutSeventyDegrees() throws {
        let view = try #require(FieldOfView(focalLength35mm: 26, width: 4032, height: 3024))
        #expect(close(view.horizontal.degrees, 67.3, 0.5))
        #expect(FieldOfView(focalLength35mm: 0, width: 4, height: 3) == nil)
        #expect(view.project([0, 0, -1]) == [0.5, 0.5])
        #expect(view.project([0, 0, 1]) == nil)
        #expect(view.project([9, 0, -1]) == nil)
    }
}

struct CameraTagTests {
    private func properties(orientation: Int = 6, gravity: [Double]? = [0, -1, 0], lens: String = "back camera") -> [CFString: Any] {
        var result: [CFString: Any] = [
            kCGImagePropertyPixelWidth: 4032, kCGImagePropertyPixelHeight: 3024, kCGImagePropertyOrientation: orientation,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSImgDirection: 90.0] as [CFString: Any],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifFocalLenIn35mmFilm: 26,
                                             kCGImagePropertyExifLensModel: lens] as [CFString: Any],
        ]
        if let gravity { result[kCGImagePropertyMakerAppleDictionary] = ["8": gravity] }
        return result
    }

    @Test func readsHeadingAndPortraitShape() throws {
        let tag = try #require(CameraTag(properties: properties()))
        #expect(close(tag.pose.heading, .pi / 2))
        #expect(close(tag.pose.pitch, 0) && close(tag.pose.roll, 0))
        #expect(tag.hasGravity)
        #expect(tag.fieldOfView.tangents.y > tag.fieldOfView.tangents.x)
    }

    @Test func gravityGivesPitch() throws {
        // Lying face up on a table, the back camera looks straight down.
        let down = try #require(CameraTag.tilt(gravity: [0, 0, -1], orientation: 6))
        #expect(close(down.pitch, -.pi / 2))
        let slightlyUp = try #require(CameraTag.tilt(gravity: [0, -cos(0.2), sin(0.2)], orientation: 6))
        #expect(close(slightlyUp.pitch, 0.2) && close(slightlyUp.roll, 0))
    }

    @Test(arguments: [(1, SIMD3(-1.0, 0, 0)), (3, SIMD3(1.0, 0, 0)), (6, SIMD3(0.0, -1, 0)), (8, SIMD3(0.0, 1, 0))])
    func everyWayOfHoldingThePhoneIsLevel(orientation: Int, gravity: SIMD3<Double>) throws {
        let tilt = try #require(CameraTag.tilt(gravity: gravity, orientation: orientation))
        #expect(close(tilt.roll, 0) && close(tilt.pitch, 0))
        // An edited copy is saved upright, and says so whichever way the phone was held.
        let edited = try #require(CameraTag.tilt(gravity: gravity, orientation: 1))
        #expect(close(edited.roll, 0))
    }

    @Test func shakenPhonesAndMissingGravityAreNotTrusted() throws {
        #expect(CameraTag.tilt(gravity: [0, -2, 0], orientation: 6) == nil)
        let tag = try #require(CameraTag(properties: properties(gravity: nil)))
        #expect(!tag.hasGravity && tag.pose.pitch == 0)
    }

    @Test func selfiesAndUntaggedPhotosAreLeftOut() {
        #expect(CameraTag(properties: properties(lens: "iPhone front camera")) == nil)
        #expect(CameraTag(properties: [:]) == nil)
        #expect(CameraTag(imageData: Data("not a photo".utf8)) == nil)
    }

    @Test func readsTheTagsOfARealFile() throws {
        let context = try #require(CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage()), data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        // Held sideways, tipped up by 0.3 and turned by 0.1.
        let up = ViewPose(heading: 0, pitch: 0.3, roll: 0.1).rotation.inverse.act([0, 1, 0])
        CGImageDestinationAddImage(destination, image, [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSImgDirection: 200.0, kCGImagePropertyGPSImgDirectionRef: "T"] as [CFString: Any],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifFocalLenIn35mmFilm: 24],
            kCGImagePropertyMakerAppleDictionary: ["8": [-up.y, up.x, -up.z]],
        ] as [CFString: Any] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        let tag = try #require(CameraTag(imageData: data as Data))
        #expect(close(tag.pose.heading.degrees, -160, 0.01))
        #expect(close(tag.pose.pitch, 0.3, 0.001) && close(tag.pose.roll, 0.1, 0.001))
    }
}

struct SunTests {
    /// Reference values: at an equinox the sun rises due east; at noon in midsummer it stands at 90 - latitude + 23.4.
    @Test func matchesKnownPositions() throws {
        let format = ISO8601DateFormatter()
        let noon = try #require(format.date(from: "2026-06-21T12:02:00Z"))
        let greenwich = Sun.pose(at: noon, latitude: 51.4779, longitude: 0)
        #expect(close(greenwich.pitch.degrees, 90 - 51.4779 + 23.44, 0.1))
        #expect(close(abs(greenwich.heading.degrees), 180, 1))
        let dawn = try #require(format.date(from: "2026-03-20T06:07:00Z"))
        let equator = Sun.pose(at: dawn, latitude: 0, longitude: 0)
        #expect(close(equator.heading.degrees, 90, 0.5))
        #expect(close(equator.pitch.degrees, 0, 1))
    }
}

struct PatchMeshTests {
    @Test func everyPointIsOnTheSphereAndFacesTheViewer() throws {
        let view = try #require(FieldOfView(focalLength35mm: 24, width: 4, height: 3))
        let mesh = PatchMesh(fieldOfView: view, radius: 8, columns: 6, rows: 4)
        #expect(mesh.positions.count == 35 && mesh.indices.count == 6 * 4 * 6)
        for (position, normal) in zip(mesh.positions, mesh.normals) {
            let fromEye = position - SIMD3(0, 0, 8)
            #expect(abs(simd_length(fromEye) - 8) < 1e-4)
            #expect(simd_dot(normal, fromEye) < 0)
        }
        for i in stride(from: 0, to: mesh.indices.count, by: 3) {
            let (a, b, c) = (mesh.positions[Int(mesh.indices[i])], mesh.positions[Int(mesh.indices[i + 1])], mesh.positions[Int(mesh.indices[i + 2])])
            #expect(simd_cross(b - a, c - a).z > 0)
        }
        #expect(mesh.textureCoordinates.first == [0, 0] && mesh.textureCoordinates.last == [1, 1])
    }
}
