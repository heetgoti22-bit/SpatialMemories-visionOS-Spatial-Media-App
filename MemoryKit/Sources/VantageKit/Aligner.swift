import Foundation
import simd

/// Corrects the compass by looking at the photos themselves.
///
/// A phone's compass is easily 10 degrees off, which is enough to show a mountain twice. Where two photos
/// overlap, the aligner finds the turn that makes the overlap match, then settles all photos together.
public struct Aligner: Sendable {
    public struct View: Sendable {
        public let tag: CameraTag
        public let picture: Picture

        public init(tag: CameraTag, picture: Picture) {
            self.tag = tag
            self.picture = picture
        }
    }

    public struct Result: Sendable {
        /// In the order of the input.
        public var poses: [ViewPose]
        /// Brightness for each photo, so neighbours match. At most 1.
        public var gains: [SIMD3<Float>]
        /// Pairs whose overlap matched.
        public var links: Int
        /// Photos connected to at least one other photo.
        public var matched: [Bool]
    }

    /// How far two compass readings can disagree.
    public var headingRange = 28.0.radians
    /// Gravity is much more precise than the compass. Without it the horizon is only assumed.
    public var pitchRange = 4.0.radians
    public var pitchRangeWithoutGravity = 16.0.radians
    /// 1 is a perfect match. Unrelated photos stay well below this.
    public var minScore: Float = 0.5

    /// How often every photo is fitted to its neighbours again after all have settled, unless they stop moving sooner.
    /// 0 when only the matches matter.
    public var polishRounds: Int

    public init(polishRounds: Int = 20) { self.polishRounds = polishRounds }

    private struct Match {
        let from: Int, to: Int
        var heading: Double, pitch: Double
        var score: Float
    }

    public func align(_ views: [View]) async -> Result {
        let details = views.map { DetailMap.pyramid(of: $0.picture, levels: 3) }
        var poses = views.map(\.tag.pose)

        var pairs: [(Int, Int)] = []
        for i in views.indices {
            for j in views.indices where j > i {
                let reach = max(views[i].tag.fieldOfView.cornerAngle, views[j].tag.fieldOfView.cornerAngle) * 1.6
                if poses[i].angle(to: poses[j]) < reach + headingRange { pairs.append((i, j)) }
            }
        }
        let start = poses
        let found = await withTaskGroup(of: Match?.self) { group in
            for (i, j) in pairs {
                group.addTask { Task.isCancelled ? nil : self.search(from: i, to: j, views: views, details: details, poses: start) }
            }
            var matches: [Match] = []
            for await match in group { if let match { matches.append(match) } }
            // Tasks finish in any order; sorting keeps the result repeatable.
            return matches.sorted { ($0.from, $0.to) < ($1.from, $1.to) }
        }

        func settle(_ matches: [Match]) -> [Double] {
            func offsets(_ difference: KeyPath<Match, Double>, priors: [Double]) -> [Double] {
                OffsetSolver(priors: priors, tolerance: 0.6.radians).solve(matches.map {
                    .init(from: $0.from, to: $0.to, difference: $0[keyPath: difference], weight: Double($0.score))
                })
            }
            let headings = offsets(\.heading, priors: views.map { _ in 0.0004 })
            // Measured pitch is worth holding on to; an assumed horizon is not.
            let pitches = offsets(\.pitch, priors: views.map { $0.tag.hasGravity ? 0.02 : 0.0004 })
            for i in views.indices {
                poses[i].heading = Angle.wrapped(start[i].heading + headings[i])
                poses[i].pitch = start[i].pitch + pitches[i]
            }
            return matches.map { match in
                hypot(headings[match.to] - headings[match.from] - match.heading, pitches[match.to] - pitches[match.from] - match.pitch)
            }
        }
        // Links that still disagree after everything has settled were wrong matches.
        let errors = settle(found)
        let kept = zip(found, errors).filter { $1 < 2.0.radians }.map(\.0)
        _ = settle(kept)

        var matched = [Bool](repeating: false, count: views.count)
        for match in kept { matched[match.from] = true; matched[match.to] = true }
        poses = polished(poses, views: views, details: details, matches: kept)
        return Result(poses: poses, gains: gains(views, poses: poses, matches: kept), links: kept.count, matched: matched)
    }

    // MARK: Comparing two photos

    /// The turn to add to `to` so that it fits on `from`: a wide search on tiny pictures, then finer steps on larger ones.
    private func search(from i: Int, to j: Int, views: [View], details: [[DetailMap]], poses: [ViewPose]) -> Match? {
        let a = views[i].tag, b = views[j].tag
        let coarse = details[i].count - 1
        let pitchRange = a.hasGravity && b.hasGravity ? pitchRange : pitchRangeWithoutGravity

        func comparison(level: Int, stride: Int) -> Comparison {
            Comparison(from: details[i][level], fromPose: poses[i], fromView: a.fieldOfView,
                       to: details[j][level], toView: b.fieldOfView, stride: stride)
        }
        func score(_ comparison: Comparison, _ heading: Double, _ pitch: Double) -> Float {
            var pose = poses[j]
            pose.heading += heading
            pose.pitch += pitch
            return comparison.score(pose)
        }

        let step = 1.0.radians
        let columns = Int(headingRange / step), rows = Int(pitchRange / step)
        let wide = comparison(level: coarse, stride: 2)
        var candidates: [Match] = []
        for row in -rows...rows {
            for column in -columns...columns {
                let heading = Double(column) * step, pitch = Double(row) * step
                let value = score(wide, heading, pitch)
                if value > 0.2 { candidates.append(Match(from: i, to: j, heading: heading, pitch: pitch, score: value)) }
            }
        }
        // The best few that are not next to each other. The right one is not always first at this size.
        candidates.sort { $0.score > $1.score }
        var chosen: [Match] = []
        for candidate in candidates where chosen.count < 4 {
            if chosen.allSatisfy({ hypot($0.heading - candidate.heading, $0.pitch - candidate.pitch) > 2.5 * step }) {
                chosen.append(candidate)
            }
        }

        for level in (0..<coarse).reversed() {
            let fine = comparison(level: level, stride: level == 0 ? 3 : 2)
            for index in chosen.indices {
                var match = chosen[index]
                match.score = score(fine, match.heading, match.pitch)
                var reach = level == coarse - 1 ? 0.5 * step : 0.125 * step
                while reach > (level == 0 ? 0.015 : 0.12) * step {
                    var best = match
                    for (dx, dy) in [(-1.0, 0.0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, 1), (-1, 1), (1, -1)] {
                        let value = score(fine, match.heading + dx * reach, match.pitch + dy * reach)
                        if value > best.score {
                            best = Match(from: i, to: j, heading: match.heading + dx * reach, pitch: match.pitch + dy * reach, score: value)
                        }
                    }
                    if best.score > match.score { match = best } else { reach /= 2 }
                }
                chosen[index] = match
            }
            chosen = chosen.max { $0.score < $1.score }.map { best in chosen.filter { $0.score > best.score - 0.15 } } ?? []
        }
        guard let best = chosen.max(by: { $0.score < $1.score }), best.score >= minScore else { return nil }
        return best
    }

    /// Settles each photo against all its neighbours at once, now also turning it around its own middle.
    ///
    /// Gravity is good to about half a degree, which is still enough to show the edge of a photo twice.
    private func polished(_ start: [ViewPose], views: [View], details: [[DetailMap]], matches: [Match]) -> [ViewPose] {
        var poses = start
        var neighbours = [[Int]](repeating: [], count: views.count)
        for match in matches { neighbours[match.from].append(match.to); neighbours[match.to].append(match.from) }
        let steps: [(Double, Double, Double)] = [(1, 0, 0), (0, 1, 0), (0, 0, 1)]
        for round in 0..<polishRounds {
            let last = poses
            for i in views.indices where !neighbours[i].isEmpty {
                if Task.isCancelled { return start }
                let comparisons = neighbours[i].map { j in
                    Comparison(from: details[j][0], fromPose: poses[j], fromView: views[j].tag.fieldOfView,
                               to: details[i][0], toView: views[i].tag.fieldOfView, stride: 3)
                }
                func score(_ pose: ViewPose) -> Float {
                    // Pictures alone cannot tell when the whole place leans. Gravity can.
                    let measured = views[i].tag.pose, isMeasured = views[i].tag.hasGravity
                    let roll = (pose.roll - measured.roll).degrees, pitch = isMeasured ? (pose.pitch - measured.pitch).degrees : 0
                    return comparisons.reduce(0) { $0 + $1.score(pose) } / Float(comparisons.count) - Float((isMeasured ? 0.004 : 0.001) * (roll * roll + pitch * pitch))
                }
                var best = poses[i], bestScore = score(best), reach = (round == 0 ? 0.4 : 0.1).radians
                while reach > 0.01.radians {
                    var moved = false
                    for step in steps {
                        for sign in [-1.0, 1] {
                            var pose = best
                            pose.heading += sign * reach * step.0
                            pose.pitch += sign * reach * step.1
                            pose.roll += sign * reach * step.2
                            let value = score(pose)
                            if value > bestScore { (best, bestScore, moved) = (pose, value, true) }
                        }
                    }
                    if !moved { reach /= 2 }
                }
                poses[i] = best
            }
            if zip(poses, last).allSatisfy({ $0.angle(to: $1) < 0.02.radians && abs($0.roll - $1.roll) < 0.02.radians }) { break }
        }
        for i in poses.indices { poses[i].heading = Angle.wrapped(poses[i].heading) }
        return poses
    }

    /// Samples one photo on a grid and looks the same directions up in the other.
    private struct Comparison {
        private let rays: [SIMD3<Float>]
        private let values: [Float]
        private let target: DetailMap
        private let tangents: SIMD2<Float>
        private let minCount: Int

        init(from: DetailMap, fromPose: ViewPose, fromView: FieldOfView, to: DetailMap, toView: FieldOfView, stride step: Int) {
            let rotation = simd_quatf(fromPose.rotation)
            var rays: [SIMD3<Float>] = [], values: [Float] = []
            let half = SIMD2<Float>(fromView.tangents)
            for y in stride(from: step / 2, to: from.height, by: step) {
                for x in stride(from: step / 2, to: from.width, by: step) {
                    let u = (Float(x) + 0.5) / Float(from.width), v = (Float(y) + 0.5) / Float(from.height)
                    rays.append(rotation.act(SIMD3((2 * u - 1) * half.x, (1 - 2 * v) * half.y, -1)))
                    values.append(from.values[y * from.width + x])
                }
            }
            self.rays = rays
            self.values = values
            target = to
            tangents = SIMD2<Float>(toView.tangents)
            minCount = max(40, rays.count / 9)
        }

        /// Normalised cross-correlation over the overlap; 0 when the overlap is too small to judge.
        func score(_ pose: ViewPose) -> Float {
            let world = simd_float3x3(simd_quatf(pose.rotation)).transpose
            var n: Float = 0, sa: Float = 0, sb: Float = 0, saa: Float = 0, sbb: Float = 0, sab: Float = 0
            for (ray, a) in zip(rays, values) {
                let p = world * ray
                guard p.z < 0 else { continue }
                let u = (p.x / -p.z / tangents.x + 1) / 2, v = (1 - p.y / -p.z / tangents.y) / 2
                guard u >= 0, u < 1, v >= 0, v < 1 else { continue }
                let b = target.sample(u: u, v: v)
                n += 1; sa += a; sb += b; saa += a * a; sbb += b * b; sab += a * b
            }
            guard n >= Float(minCount) else { return 0 }
            let va = saa - sa * sa / n, vb = sbb - sb * sb / n
            // A patch of plain sky matches everything.
            guard va / n > 2e-5, vb / n > 2e-5 else { return 0 }
            return (sab - sa * sb / n) / (va * vb).squareRoot()
        }
    }

    // MARK: Matching exposure

    private func gains(_ views: [View], poses: [ViewPose], matches: [Match]) -> [SIMD3<Float>] {
        var links: [[OffsetSolver.Link]] = [[], [], []]
        for match in matches {
            let a = views[match.from], b = views[match.to]
            let rotationA = poses[match.from].rotation, inverseB = poses[match.to].rotation.inverse
            var sumA = SIMD3<Double>.zero, sumB = SIMD3<Double>.zero, count = 0
            for y in 0..<24 {
                for x in 0..<24 {
                    let u = (Double(x) + 0.5) / 24, v = (Double(y) + 0.5) / 24
                    let ray = SIMD3((2 * u - 1) * a.tag.fieldOfView.tangents.x, (1 - 2 * v) * a.tag.fieldOfView.tangents.y, -1)
                    guard let point = b.tag.fieldOfView.project(inverseB.act(rotationA.act(ray))) else { continue }
                    let ca = a.picture.colour(u: u, v: v), cb = b.picture.colour(u: point.x, v: point.y)
                    // Clipped highlights say nothing about exposure.
                    guard ca.x + ca.y + ca.z < 2.9, cb.x + cb.y + cb.z < 2.9 else { continue }
                    sumA += SIMD3(Double(ca.x), Double(ca.y), Double(ca.z))
                    sumB += SIMD3(Double(cb.x), Double(cb.y), Double(cb.z))
                    count += 1
                }
            }
            guard count > 20 else { continue }
            for channel in 0..<3 {
                let difference = log((sumA[channel] + 1) / (sumB[channel] + 1))
                links[channel].append(.init(from: match.from, to: match.to, difference: difference, weight: 1))
            }
        }
        let solver = OffsetSolver(priors: views.map { _ in 0.05 }, tolerance: 0.2)
        let logs = links.map { solver.solve($0) }
        let brightest = logs.flatMap(\.self).max() ?? 0
        return views.indices.map { i in
            SIMD3(Float(exp(logs[0][i] - brightest)), Float(exp(logs[1][i] - brightest)), Float(exp(logs[2][i] - brightest)))
        }
    }
}

extension FieldOfView {
    /// Where a direction in the camera's own axes lands in the photo, from 0 at the top left to 1.
    public func project(_ direction: SIMD3<Double>) -> SIMD2<Double>? {
        guard direction.z < 0 else { return nil }
        let u = (direction.x / -direction.z / tangents.x + 1) / 2, v = (1 - direction.y / -direction.z / tangents.y) / 2
        return (0..<1).contains(u) && (0..<1).contains(v) ? SIMD2(u, v) : nil
    }
}

extension simd_quatf {
    init(_ q: simd_quatd) { self.init(vector: SIMD4<Float>(q.vector)) }
}
