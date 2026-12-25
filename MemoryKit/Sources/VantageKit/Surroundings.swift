import Foundation
import simd

/// Soft colour for every direction that no photo covers.
///
/// The photos are painted onto a small map of the whole sphere, and their colours spread into the gaps.
/// It suggests the light of the place without pretending to know what was there.
public enum Surroundings {
    /// Row 0 looks straight up. Column 0 looks south, and the middle column looks north.
    public static func map(of views: [Aligner.View], poses: [ViewPose], gains: [SIMD3<Float>],
                           width: Int = 256) -> Picture {
        let height = width / 2
        let cameras = zip(views, poses).map { view, pose in (view: view, inverse: pose.rotation.inverse) }
        var pixels = [SIMD4<Float>](repeating: .zero, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let direction = direction(u: (Double(x) + 0.5) / Double(width), v: (Double(y) + 0.5) / Double(height))
                var sum = SIMD4<Float>.zero
                for (index, camera) in cameras.enumerated() {
                    guard let point = camera.view.tag.fieldOfView.project(camera.inverse.act(direction)) else { continue }
                    let edge = min(point.x, 1 - point.x, point.y, 1 - point.y)
                    let weight = Float(min(edge * 6, 1) + 0.01)
                    let gain = gains.indices.contains(index) ? gains[index] : .one
                    var colour = camera.view.picture.colour(u: point.x, v: point.y) * SIMD4(gain, 0)
                    colour.w = 1
                    sum += colour * weight
                }
                pixels[y * width + x] = sum.w > 0 ? sum / sum.w : .zero
            }
        }
        let filled = fill(pixels, width: width, height: height)
        return Picture(width: width, height: height, pixels: soften(filled, width: width, height: height))
    }

    static func direction(u: Double, v: Double) -> SIMD3<Double> {
        ViewPose(heading: (u - 0.5) * 2 * .pi, pitch: (0.5 - v) * .pi).forward
    }

    /// Averages the known pixels into ever smaller maps, then fills the holes from the smaller ones.
    ///
    /// The smallest maps stay divided into bands of equal height above the horizon. Otherwise the ground would
    /// bleed into the sky.
    private static func fill(_ pixels: [SIMD4<Float>], width: Int, height: Int) -> [SIMD4<Float>] {
        guard pixels.contains(where: { $0.w == 0 }) else { return pixels }
        guard width > 1 else { return fillBands(pixels) }
        let stepY = height > 16 ? 2 : 1, w = width / 2, h = height / stepY
        var smaller = [SIMD4<Float>](repeating: .zero, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                var sum = SIMD4<Float>.zero
                for dy in 0..<stepY {
                    let left = (y * stepY + dy) * width + x * 2
                    sum += pixels[left]
                    sum += pixels[left + 1]
                }
                smaller[y * w + x] = sum.w > 0 ? sum / sum.w : .zero
            }
        }
        smaller = fill(smaller, width: w, height: h)
        return pixels.indices.map { i in
            guard pixels[i].w == 0 else { return pixels[i] }
            let x = (Float(i % width) + 0.5) / 2 - 0.5, y = (Float(i / width) + 0.5) / Float(stepY) - 0.5
            let x0 = Int(x.rounded(.down)), y0 = Int(y.rounded(.down)), fx = x - Float(x0), fy = y - Float(y0)
            // The left and right edges of the map meet behind the viewer.
            func at(_ x: Int, _ y: Int) -> SIMD4<Float> { smaller[min(max(y, 0), h - 1) * w + (x + w) % w] }
            return (at(x0, y0) * (1 - fx) + at(x0 + 1, y0) * fx) * (1 - fy)
                + (at(x0, y0 + 1) * (1 - fx) + at(x0 + 1, y0 + 1) * fx) * fy
        }
    }

    /// One colour for each band. An empty band takes the nearest one that has a colour.
    private static func fillBands(_ bands: [SIMD4<Float>]) -> [SIMD4<Float>] {
        let known = bands.indices.filter { bands[$0].w > 0 }
        return bands.indices.map { band in
            known.min { abs($0 - band) < abs($1 - band) }.map { bands[$0] } ?? SIMD4(0.1, 0.1, 0.12, 1)
        }
    }

    private static func soften(_ pixels: [SIMD4<Float>], width: Int, height: Int) -> [SIMD4<Float>] {
        var pixels = pixels
        let radius = max(1, width / 64)
        for _ in 0..<2 {
            for vertical in [false, true] {
                let source = pixels
                for y in 0..<height {
                    for x in 0..<width {
                        var sum = SIMD4<Float>.zero
                        for d in -radius...radius {
                            let row = vertical ? min(max(y + d, 0), height - 1) : y
                            let column = vertical ? x : (x + d + width) % width
                            sum += source[row * width + column]
                        }
                        pixels[y * width + x] = sum / Float(2 * radius + 1)
                    }
                }
            }
        }
        return pixels
    }
}
