import CoreGraphics
import Foundation
import simd
import Testing
@testable import VantageKit

/// A made-up world that has a colour in every direction, so the right answer is always known.
private struct World {
    var lights: [(direction: SIMD3<Double>, size: Double, colour: SIMD3<Float>)]

    init(seed: UInt64) {
        var state = seed
        func random() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 11) / Double(1 << 53)
        }
        lights = (0..<500).map { _ in
            let direction = ViewPose(heading: random() * 2 * .pi, pitch: (random() - 0.5) * 1.6).forward
            return (direction, 0.02 + random() * 0.07, SIMD3(Float(random()), Float(random()), Float(random())))
        }
    }

    func picture(_ pose: ViewPose, _ view: FieldOfView, gain: Float = 1, width: Int = 160) -> Picture {
        let height = Int(Double(width) * view.tangents.y / view.tangents.x)
        let near = lights.filter { simd_dot($0.direction, pose.forward) > cos(view.cornerAngle + 0.1) }
        let pixels = (0..<width * height).map { i -> SIMD4<Float> in
            let u = (Double(i % width) + 0.5) / Double(width), v = (Double(i / width) + 0.5) / Double(height)
            let ray = simd_normalize(pose.rotation.act(SIMD3((2 * u - 1) * view.tangents.x, (1 - 2 * v) * view.tangents.y, -1)))
            var colour = SIMD3<Float>(repeating: 0.25)
            for light in near where simd_dot(ray, light.direction) > cos(light.size) { colour = light.colour * 0.8 }
            return SIMD4(colour * gain, 1)
        }
        return Picture(width: width, height: height, pixels: pixels)
    }
}

private let wide = FieldOfView(focalLength35mm: 24, width: 4, height: 3)!

struct AlignerTests {
    /// Real directions, and what a poor compass said about them.
    private let truths = [0.0, 32, 61, 95, 128].map { ViewPose(heading: $0.radians, pitch: 0.05, roll: 0.02) }
    private let errors = [0.0, 11, -9, 6, -12].map(\.radians)

    private func views(hasGravity: Bool = true, pitchErrors: [Double]? = nil, gains: [Float]? = nil) -> [Aligner.View] {
        let world = World(seed: 5)
        return truths.indices.map { i in
            var reading = truths[i]
            reading.heading += errors[i]
            reading.pitch += pitchErrors?[i] ?? 0
            return Aligner.View(tag: CameraTag(pose: reading, fieldOfView: wide, hasGravity: hasGravity),
                                picture: world.picture(truths[i], wide, gain: gains?[i] ?? 1))
        }
    }

    private func worstNeighbourError(_ poses: [ViewPose]) -> Double {
        (1..<poses.count).map { i in
            let found = poses[i - 1].rotation.inverse * poses[i].rotation, right = truths[i - 1].rotation.inverse * truths[i].rotation
            return (2 * acos(min(abs((right.inverse * found).real), 1))).degrees
        }.max()!
    }

    @Test func correctsAPoorCompass() async {
        let views = views()
        #expect(worstNeighbourError(views.map(\.tag.pose)) > 15)
        let result = await Aligner().align(views)
        #expect(!result.matched.contains(false))
        #expect(result.links >= 4)
        #expect(worstNeighbourError(result.poses) < 0.4)
    }

    @Test func correctsTheHorizonWhenGravityIsMissing() async {
        let result = await Aligner().align(views(hasGravity: false, pitchErrors: [0, 0.12, -0.1, 0.05, 0.14]))
        #expect(worstNeighbourError(result.poses) < 0.5)
    }

    @Test func evensOutExposure() async {
        let gains: [Float] = [1, 0.7, 1, 0.8, 1]
        let result = await Aligner().align(views(gains: gains))
        let evened = zip(gains, result.gains).map { $0 * $1.x }
        #expect(evened.max()! / evened.min()! < 1.12)
        #expect(result.gains.allSatisfy { $0.max() <= 1.0001 })
    }

    @Test func leavesUnrelatedPhotosWhereTheCompassPutThem() async {
        let tags = [0.0, 30].map { CameraTag(pose: ViewPose(heading: $0.radians), fieldOfView: wide, hasGravity: true) }
        let result = await Aligner().align([
            .init(tag: tags[0], picture: World(seed: 1).picture(tags[0].pose, wide)),
            .init(tag: tags[1], picture: World(seed: 2).picture(tags[1].pose, wide)),
        ])
        #expect(result.links == 0 && result.matched == [false, false])
        #expect(result.poses == tags.map(\.pose))
    }

    @Test func plainSkyMatchesNothing() async {
        let sky = Picture(width: 64, height: 48, pixels: Array(repeating: SIMD4(0.4, 0.6, 0.9, 1), count: 64 * 48))
        let tags = [0.0, 20].map { CameraTag(pose: ViewPose(heading: $0.radians), fieldOfView: wide, hasGravity: true) }
        #expect(await Aligner().align(tags.map { .init(tag: $0, picture: sky) }).links == 0)
        #expect(await Aligner().align([]).poses.isEmpty)
    }
}

struct OffsetSolverTests {
    @Test func oneWrongLinkDoesNotSpoilTheRest() {
        let truth = [0.0, 1, 3, 2, 5]
        var links: [OffsetSolver.Link] = []
        for i in truth.indices { for j in truth.indices where j > i { links.append(.init(from: i, to: j, difference: truth[j] - truth[i], weight: 1)) } }
        links.append(.init(from: 0, to: 4, difference: -20, weight: 1))
        let offsets = OffsetSolver(priors: Array(repeating: 1e-6, count: 5), tolerance: 0.05).solve(links)
        for i in truth.indices { #expect(abs(offsets[i] - offsets[0] - truth[i]) < 0.05) }
    }

    @Test func withoutLinksNothingMoves() {
        #expect(OffsetSolver(priors: [1, 1, 1], tolerance: 1).solve([]) == [0, 0, 0])
    }
}

struct SurroundingsTests {
    @Test func gapsTakeTheColourOfThePhotosNearby() {
        let red = Picture(width: 8, height: 6, pixels: Array(repeating: SIMD4(0.8, 0.1, 0.1, 1), count: 48))
        let blue = Picture(width: 8, height: 6, pixels: Array(repeating: SIMD4(0.1, 0.1, 0.8, 1), count: 48))
        let poses = [ViewPose(heading: .pi / 2), ViewPose(heading: -.pi / 2)]
        let views = zip(poses, [red, blue]).map { Aligner.View(tag: CameraTag(pose: $0, fieldOfView: wide, hasGravity: true), picture: $1) }
        let map = Surroundings.map(of: views, poses: poses, gains: [.one, .one], width: 64)
        #expect(map.width == 64 && map.height == 32)
        let east = map.colour(u: 0.75, v: 0.5), west = map.colour(u: 0.25, v: 0.5)
        #expect(east.x > 0.7 && west.z > 0.7)
        #expect(map.pixels.allSatisfy { $0.x + $0.z > 0.5 })
    }

    @Test func theGroundDoesNotBleedIntoTheSky() {
        // Blue above the horizon and green below.
        let picture = Picture(width: 8, height: 6, pixels: (0..<48).map { $0 < 24 ? SIMD4(0, 0, 1, 1) : SIMD4(0, 1, 0, 1) })
        let pose = ViewPose(heading: 0)
        let view = Aligner.View(tag: CameraTag(pose: pose, fieldOfView: wide, hasGravity: true), picture: picture)
        let map = Surroundings.map(of: [view], poses: [pose], gains: [.one], width: 128)
        for u in [0.02, 0.5, 0.98] {
            #expect(map.colour(u: u, v: 0.05).z > 0.95)
            #expect(map.colour(u: u, v: 0.95).y > 0.95)
        }
    }

    @Test func noPhotosGiveADarkRoom() {
        let map = Surroundings.map(of: [], poses: [], gains: [], width: 16)
        #expect(map.pixels.allSatisfy { $0.x < 0.2 })
    }
}

struct PictureTests {
    @Test func scalesAnImageAndKeepsItsColours() throws {
        let context = try #require(CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 100, width: 400, height: 100)) // Core Graphics counts rows from the bottom.
        let image = try #require(context.makeImage())
        let picture = try #require(Picture(image, maxSide: 100))
        #expect(picture.width == 100 && picture.height == 50)
        #expect(picture.colour(u: 0.5, v: 0.1).x > 0.95)
        #expect(picture.colour(u: 0.5, v: 0.9).x < 0.05)
    }
}

struct PolishTests {
    @Test func straightensTiltedPhotos() async {
        let world = World(seed: 9)
        let truths = [0.0, 25, 50, 75].map { ViewPose(heading: $0.radians, pitch: 0.03) }
        let views = zip(truths, [0.0, 1.5, -1.5, 1]).map { truth, roll in
            var reading = truth
            reading.roll += roll.radians
            return Aligner.View(tag: CameraTag(pose: reading, fieldOfView: wide, hasGravity: true), picture: world.picture(truth, wide))
        }
        func worst(_ poses: [ViewPose]) -> Double {
            (1..<poses.count).map { i in
                let found = poses[i - 1].rotation.inverse * poses[i].rotation, right = truths[i - 1].rotation.inverse * truths[i].rotation
                return (2 * acos(min(abs((right.inverse * found).real), 1))).degrees
            }.max()!
        }
        #expect(worst(await Aligner(polishRounds: 0).align(views).poses) > 2)
        let poses = await Aligner().align(views).poses
        #expect(worst(poses) < 0.5)
        // The place as a whole stays as level as gravity said.
        #expect(poses.allSatisfy { abs($0.roll.degrees) < 1 && abs($0.pitch.degrees - truths[0].pitch.degrees) < 1 })
    }

    @Test func readsTimeZoneOffsets() {
        #expect(CameraTag.seconds(fromOffset: "+02:00") == 7200)
        #expect(CameraTag.seconds(fromOffset: "-03:30") == -12600)
        #expect(CameraTag.seconds(fromOffset: "-00:30") == -1800)
        #expect(CameraTag.seconds(fromOffset: "UTC") == nil)
    }
}
