import Foundation
import simd
import VantageKit

/// Measures the aligner on scenes where the right answer is known.
struct Evaluation {
    let renderer: Renderer
    var scenes = 24
    var firstSeed = 100

    func run() async throws {
        var before: [Double] = [], after: [Double] = [], placed = 0, total = 0, unmatched = 0
        var absoluteBefore: [Double] = [], absoluteAfter: [Double] = [], seconds: [Double] = []
        print("scene,photos,links,neighbour error before,neighbour error after,photos within 1.5 degrees,seconds")
        for index in 0..<scenes {
            var random = Random(state: UInt64(firstSeed + index))
            let sun = ViewPose(heading: .random(in: 0..<(2 * .pi), using: &random), pitch: Double.random(in: 4...45, using: &random).radians)
            let scene = SceneSettings(seed: Float(firstSeed + index), sun: sun, clouds: .random(in: 0.1...1, using: &random))
            let noise = SensorNoise(), bias = random.normal(noise.headingBias).radians
            let count = Int.random(in: 8...18, using: &random)
            var heading = Double.random(in: 0..<360, using: &random)
            var views: [Aligner.View] = [], truths: [ViewPose] = []
            for _ in 0..<count {
                // Someone turning on the spot and taking overlapping photos, now and then with another lens.
                heading += Double.random(in: 14...38, using: &random)
                let truth = ViewPose(heading: Angle.wrapped(heading.radians), pitch: (2 + random.normal(6)).radians, roll: random.normal(2).radians)
                let isPortrait = Double.random(in: 0..<1, using: &random) < 0.4
                let focal = [24.0, 24, 24, 13, 48].randomElement(using: &random)!
                let size = isPortrait ? (w: 480, h: 640) : (w: 640, h: 480)
                let view = FieldOfView(focalLength35mm: focal, width: Double(size.w), height: Double(size.h))!
                let image = try renderer.render(scene, centre: .zero, position: [random.normal(0.4), random.normal(0.4)], pose: truth,
                                                view: view, width: size.w, height: size.h, exposure: Float(exp2(random.normal(0.3))), grain: 0.03)
                let tag = CameraTag(pose: noise.reading(of: truth, bias: bias, using: &random), fieldOfView: view, hasGravity: true)
                views.append(.init(tag: tag, picture: Picture(image)!))
                truths.append(truth)
            }
            let started = ContinuousClock.now
            let result = await Aligner().align(views)
            let time = (ContinuousClock.now - started) / .seconds(1)

            let old = Self.neighbourErrors(views.map(\.tag.pose), truths, views), new = Self.neighbourErrors(result.poses, truths, views)
            // The compass bias is shared, so it cannot be seen in the photos. Position in the scene is judged without it.
            let turns = zip(result.poses, truths).map { Angle.wrapped($0.heading - $1.heading) }
            let common = median(turns)
            let good = zip(result.poses, truths).filter { pose, truth in
                var moved = pose
                moved.heading -= common
                return moved.angle(to: truth) < 1.5.radians
            }.count
            before += old; after += new; placed += good; total += count; seconds.append(time)
            unmatched += result.matched.count { !$0 }
            absoluteBefore += zip(views, truths).map { abs(Angle.wrapped($0.tag.pose.heading - $1.heading)).degrees }
            absoluteAfter += turns.map { abs($0).degrees }
            print([String(firstSeed + index), String(count), String(result.links), format(median(old)), format(median(new)),
                   "\(good)/\(count)", format(time)].joined(separator: ","))
        }
        print("""

        \(scenes) generated scenes, \(total) photos, \(before.count) overlapping pairs
        Error between overlapping photos, median: \(format(median(before))) -> \(format(median(after))) degrees
        Error between overlapping photos, 90th percentile: \(format(quantile(before, 0.9))) -> \(format(quantile(after, 0.9))) degrees
        Photos within 1.5 degrees of their true place among the others: \(placed) of \(total) (\(format(100 * Double(placed) / Double(total)))%)
        Photos that matched no other photo: \(unmatched)
        Compass error, median: \(format(median(absoluteBefore))) -> \(format(median(absoluteAfter))) degrees
        Time to align one scene on this Mac, median: \(format(median(seconds))) s
        """)
    }

    /// How wrong the turn between two photos is, for every pair that really overlaps.
    static func neighbourErrors(_ poses: [ViewPose], _ truths: [ViewPose], _ views: [Aligner.View]) -> [Double] {
        var errors: [Double] = []
        for i in poses.indices {
            for j in poses.indices where j > i {
                let reach = (views[i].tag.fieldOfView.horizontal + views[j].tag.fieldOfView.horizontal) / 2
                guard truths[i].angle(to: truths[j]) < 0.7 * reach else { continue }
                // The whole turn from one photo to the other, so a tilted photo counts as well.
                let found = poses[i].rotation.inverse * poses[j].rotation, right = truths[i].rotation.inverse * truths[j].rotation
                errors.append(2 * acos(min(abs((right.inverse * found).real), 1)) * 180 / .pi)
            }
        }
        return errors
    }
}

func quantile(_ values: [Double], _ q: Double) -> Double {
    guard !values.isEmpty else { return .nan }
    return values.sorted()[min(Int(Double(values.count) * q), values.count - 1)]
}

func median(_ values: [Double]) -> Double { quantile(values, 0.5) }

func format(_ value: Double) -> String { String(format: "%.2f", value) }
