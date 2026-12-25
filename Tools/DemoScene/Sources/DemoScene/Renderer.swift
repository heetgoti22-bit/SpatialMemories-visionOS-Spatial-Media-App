import CoreGraphics
import Foundation
import Metal
import simd
import VantageKit

/// Must match `Camera` in the shader.
private struct Camera {
    var position, right, up, back, sun: SIMD3<Float>
    var tangents, centre: SIMD2<Float>
    var seed, exposure, grain, clouds: Float
}

struct SceneSettings {
    var seed: Float
    var sun: ViewPose
    var clouds: Float = 0.6
}

final class Renderer {
    private let queue: MTLCommandQueue
    private let photo: MTLComputePipelineState
    private let ground: MTLComputePipelineState

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw CocoaError(.featureUnsupported) }
        let library = try device.makeLibrary(source: shaderSource, options: nil)
        self.queue = queue
        photo = try device.makeComputePipelineState(function: library.makeFunction(name: "photo")!)
        ground = try device.makeComputePipelineState(function: library.makeFunction(name: "ground")!)
    }

    /// `centre` and `position` are metres east and south of the scene's origin. The camera is at eye height above the ground, or above the jetty.
    func render(_ scene: SceneSettings, centre: SIMD2<Double>, position: SIMD2<Double>, pose: ViewPose, view: FieldOfView,
                width: Int, height: Int, exposure: Float = 1, grain: Float = 0.012) throws -> CGImage {
        let rotation = simd_float3x3(simd_quatf(vector: SIMD4<Float>(pose.rotation.vector)))
        var camera = Camera(position: [Float(position.x), 0, Float(position.y)], right: rotation.columns.0, up: rotation.columns.1,
                            back: rotation.columns.2, sun: SIMD3<Float>(scene.sun.forward), tangents: SIMD2<Float>(view.tangents), centre: SIMD2<Float>(centre),
                            seed: scene.seed, exposure: exposure, grain: grain, clouds: scene.clouds)
        let device = queue.device
        let buffer = device.makeBuffer(length: 4, options: .storageModeShared)!
        try run { encoder in
            encoder.setComputePipelineState(ground)
            encoder.setBytes(&camera, length: MemoryLayout<Camera>.stride, index: 0)
            encoder.setBuffer(buffer, offset: 0, index: 1)
            encoder.dispatchThreads(MTLSize(width: 1, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1))
        }
        camera.position.y = max(buffer.contents().load(as: Float.self), 1.22) + 1.65

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.shaderWrite, .shaderRead]
        descriptor.storageMode = .shared
        let texture = device.makeTexture(descriptor: descriptor)!
        // Small tiles, because the system stops GPU work that takes too long.
        let tile = 256
        for y in stride(from: 0, to: height, by: tile) {
            for x in stride(from: 0, to: width, by: tile) {
                var origin = SIMD2<UInt32>(UInt32(x), UInt32(y))
                try run { encoder in
                    encoder.setComputePipelineState(photo)
                    encoder.setBytes(&camera, length: MemoryLayout<Camera>.stride, index: 0)
                    encoder.setBytes(&origin, length: 8, index: 1)
                    encoder.setTexture(texture, index: 0)
                    encoder.dispatchThreads(MTLSize(width: tile, height: tile, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
                }
            }
        }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        return context.makeImage()!
    }

    private func run(_ encode: (MTLComputeCommandEncoder) -> Void) throws {
        let commands = queue.makeCommandBuffer()!, encoder = commands.makeComputeCommandEncoder()!
        encode(encoder)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw error }
    }
}
