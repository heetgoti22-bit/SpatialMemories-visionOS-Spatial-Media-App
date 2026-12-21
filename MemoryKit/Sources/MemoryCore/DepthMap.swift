import Foundation

/// Depth for one photo, scaled so 0 is farthest and 1 is nearest. Rows start at the top.
public struct DepthMap: Sendable, Equatable {
    public let width: Int
    public let height: Int
    /// 0...65535 stands for 0...1. Sixteen bits keep the surface smooth at half the size of `Float`.
    public let values: [UInt16]

    /// Normalises raw model output, where bigger means nearer. Returns `nil` when the size does not match.
    public init?(raw: [Float], width: Int, height: Int, blurRadius: Int = 2) {
        guard width > 0, height > 0, raw.count == width * height else { return nil }
        let finite = raw.filter(\.isFinite)
        guard let low = finite.min(), let high = finite.max() else { return nil }
        let range = high - low
        // A flat result has no depth to show; leave the photo flat.
        let normalised = raw.map { range > 0 && $0.isFinite ? ($0 - low) / range : 0 }
        let smooth = Self.boxBlur(normalised, width: width, height: height, radius: blurRadius)
        self.width = width
        self.height = height
        values = smooth.map { UInt16((min(max($0, 0), 1) * 65535).rounded()) }
    }

    /// Softens depth edges, which otherwise stretch like rubber.
    static func boxBlur(_ source: [Float], width: Int, height: Int, radius: Int) -> [Float] {
        guard radius > 0 else { return source }
        func pass(_ input: [Float], count: Int, lines: Int, step: Int, lineStep: Int) -> [Float] {
            var output = input
            for line in 0..<lines {
                let base = line * lineStep
                func at(_ i: Int) -> Float { input[base + min(max(i, 0), count - 1) * step] }
                var sum: Float = 0
                for i in -radius...radius { sum += at(i) }
                for i in 0..<count {
                    output[base + i * step] = sum / Float(2 * radius + 1)
                    sum += at(i + radius + 1) - at(i - radius)
                }
            }
            return output
        }
        let rows = pass(source, count: width, lines: height, step: 1, lineStep: width)
        return pass(rows, count: height, lines: width, step: width, lineStep: 1)
    }

    /// Bilinear sample with `u` and `v` in 0...1, measured from the top left.
    public func sample(u: Float, v: Float) -> Float {
        let x = min(max(u, 0), 1) * Float(width - 1)
        let y = min(max(v, 0), 1) * Float(height - 1)
        let x0 = Int(x), y0 = Int(y)
        let x1 = min(x0 + 1, width - 1), y1 = min(y0 + 1, height - 1)
        let fx = x - Float(x0), fy = y - Float(y0)
        func value(_ x: Int, _ y: Int) -> Float { Float(values[y * width + x]) / 65535 }
        let top = value(x0, y0) * (1 - fx) + value(x1, y0) * fx
        let bottom = value(x0, y1) * (1 - fx) + value(x1, y1) * fx
        return top * (1 - fy) + bottom * fy
    }

    public func encoded() -> Data {
        var data = Data()
        for size in [UInt32(width), UInt32(height)] {
            withUnsafeBytes(of: size.littleEndian) { data.append(contentsOf: $0) }
        }
        values.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }

    public init?(decoding data: Data) {
        guard data.count >= 8 else { return nil }
        let (w, h) = data.withUnsafeBytes {
            (Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))),
             Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self))))
        }
        guard w > 0, h > 0, w <= 16384, h <= 16384, data.count == 8 + w * h * 2 else { return nil }
        width = w
        height = h
        values = [UInt16](unsafeUninitializedCapacity: w * h) { buffer, used in
            data.dropFirst(8).copyBytes(to: UnsafeMutableRawBufferPointer(buffer))
            used = w * h
        }
    }
}
