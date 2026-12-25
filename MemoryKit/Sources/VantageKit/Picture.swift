import CoreGraphics
import Foundation

/// A small picture with linear access to its pixels. Rows start at the top.
public struct Picture: Sendable {
    public let width: Int
    public let height: Int
    /// Red, green and blue from 0 to 1; the fourth value is unused.
    public private(set) var pixels: [SIMD4<Float>]

    public init(width: Int, height: Int, pixels: [SIMD4<Float>]) {
        precondition(pixels.count == width * height && width > 0 && height > 0)
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// Scales the image so its longest side has `maxSide` pixels.
    public init?(_ image: CGImage, maxSide: Int = 256) {
        let scale = Double(maxSide) / Double(max(image.width, image.height, 1))
        let width = max(1, Int(Double(image.width) * scale)), height = max(1, Int(Double(image.height) * scale))
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            // `.high` moves the picture by a fraction of a pixel, which the aligner would take for a turn.
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        let pixels = stride(from: 0, to: bytes.count, by: 4).map { i -> SIMD4<Float> in
            let bytes = SIMD4<UInt8>(bytes[i], bytes[i + 1], bytes[i + 2], 255)
            return SIMD4<Float>(bytes) / 255
        }
        self.init(width: width, height: height, pixels: pixels)
    }

    /// `u` and `v` run from 0 at the top left to 1.
    public func colour(u: Double, v: Double) -> SIMD4<Float> {
        let x = min(max(Int(u * Double(width)), 0), width - 1), y = min(max(Int(v * Double(height)), 0), height - 1)
        return pixels[y * width + x]
    }
}

/// The fine structure of a picture: brightness with its slow changes removed, so exposure and vignetting do not matter.
struct DetailMap: Sendable {
    let width: Int
    let height: Int
    let values: [Float]

    /// Half the size each time, so the last level is the coarsest.
    static func pyramid(of picture: Picture, levels: Int) -> [DetailMap] {
        var width = picture.width, height = picture.height
        var luma = picture.pixels.map { 0.2126 * $0.x + 0.7152 * $0.y + 0.0722 * $0.z }
        var result: [DetailMap] = []
        for level in 0..<levels {
            if level > 0 {
                let w = max(width / 2, 1), h = max(height / 2, 1)
                luma = (0..<w * h).map { i in
                    let x = min(i % w * 2, width - 1), y = min(i / w * 2, height - 1)
                    let x1 = min(x + 1, width - 1), y1 = min(y + 1, height - 1)
                    return (luma[y * width + x] + luma[y * width + x1] + luma[y1 * width + x] + luma[y1 * width + x1]) / 4
                }
                (width, height) = (w, h)
            }
            let slow = blurred(luma, width: width, height: height, radius: max(2, width / 10))
            result.append(DetailMap(width: width, height: height, values: zip(luma, slow).map { $0 - $1 }))
        }
        return result
    }

    /// Bilinear. Only for points inside the picture.
    @inline(__always)
    func sample(u: Float, v: Float) -> Float {
        let x = min(max(u * Float(width) - 0.5, 0), Float(width - 1)), y = min(max(v * Float(height) - 0.5, 0), Float(height - 1))
        let x0 = Int(x), y0 = Int(y), x1 = min(x0 + 1, width - 1), y1 = min(y0 + 1, height - 1)
        let fx = x - Float(x0), fy = y - Float(y0)
        return values.withUnsafeBufferPointer { p in
            (p[y0 * width + x0] * (1 - fx) + p[y0 * width + x1] * fx) * (1 - fy)
                + (p[y1 * width + x0] * (1 - fx) + p[y1 * width + x1] * fx) * fy
        }
    }

    /// A box blur by running sums, first along the rows and then along the columns.
    static func blurred(_ values: [Float], width: Int, height: Int, radius: Int) -> [Float] {
        func pass(_ input: [Float], count: Int, lines: Int, step: Int, lineStep: Int) -> [Float] {
            var output = input
            for line in 0..<lines {
                let base = line * lineStep
                var sum: Float = 0, used: Float = 0
                for i in 0..<min(radius, count) { sum += input[base + i * step]; used += 1 }
                for i in 0..<count {
                    if i + radius < count { sum += input[base + (i + radius) * step]; used += 1 }
                    if i - radius - 1 >= 0 { sum -= input[base + (i - radius - 1) * step]; used -= 1 }
                    output[base + i * step] = sum / used
                }
            }
            return output
        }
        let rows = pass(values, count: width, lines: height, step: 1, lineStep: width)
        return pass(rows, count: height, lines: width, step: width, lineStep: 1)
    }
}
