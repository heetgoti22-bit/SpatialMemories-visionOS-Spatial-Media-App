import LayoutKit
import MemoryCore
import Metal
import RealityKit

/// Must match `GridVertex` in Displace.metal exactly.
private struct GridVertex {
    var position: SIMD3<Float>
    var normal: SIMD3<Float>
    var uv: SIMD2<Float>
}

/// Must match `GridParams` in Displace.metal exactly.
private struct GridParams {
    var gridSize: SIMD2<UInt32>
    var planeSize: SIMD2<Float>
    var depthScale: Float
}

/// Builds a gently three-dimensional surface from a photo's depth.
///
/// The headset draws each eye from its own position, so a real surface gives parallax by itself.
@MainActor
final class ParallaxRenderer {
    enum RenderError: Error { case metalUnavailable }

    static let shared = ParallaxRenderer()

    private let queue: MTLCommandQueue?
    private let pipeline: MTLComputePipelineState?

    private init() {
        let device = MTLCreateSystemDefaultDevice()
        queue = device?.makeCommandQueue()
        pipeline = device?.makeDefaultLibrary()?.makeFunction(name: "displaceGrid")
            .flatMap { try? device?.makeComputePipelineState(function: $0) }
    }

    /// How far the nearest point stands out, as a share of the photo's width.
    /// About 4 cm for a 30 cm photo; more looks fake and can be uncomfortable.
    private static let depthPerWidth: Float = 0.12

    /// Uses the Metal shader, or the slower CPU mesh when Metal is not available.
    func mesh(depth: DepthMap, size: SIMD2<Float>) throws -> MeshResource {
        let grid = GridMesh(size: size)
        let scale = size.x * Self.depthPerWidth
        do {
            return try metalMesh(depth: depth, grid: grid, depthScale: scale)
        } catch {
            return try cpuMesh(depth: depth, grid: grid, depthScale: scale)
        }
    }

    private func cpuMesh(depth: DepthMap, grid: GridMesh, depthScale: Float) throws -> MeshResource {
        let shape = grid.displaced(depthScale: depthScale) { u, v in depth.sample(u: u, v: v) }
        var descriptor = MeshDescriptor(name: "parallax")
        descriptor.positions = MeshBuffer(shape.positions)
        descriptor.normals = MeshBuffer(shape.normals)
        descriptor.textureCoordinates = MeshBuffer(grid.textureCoordinates())
        descriptor.primitives = .triangles(grid.indices())
        return try MeshResource.generate(from: [descriptor])
    }

    private func metalMesh(depth: DepthMap, grid: GridMesh, depthScale: Float) throws -> MeshResource {
        guard let queue, let pipeline,
              let texture = depthTexture(depth, device: queue.device),
              let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeComputeCommandEncoder() else { throw RenderError.metalUnavailable }

        // Metal requires every encoder to be ended, even when an error is thrown below.
        let mesh: LowLevelMesh
        do {
            mesh = try makeGrid(grid, depthScale: depthScale)
        } catch {
            encoder.endEncoding()
            throw error
        }

        var params = GridParams(gridSize: SIMD2(repeating: UInt32(grid.side)), planeSize: grid.size, depthScale: depthScale)
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(mesh.replace(bufferIndex: 0, using: commands), offset: 0, index: 0)
        encoder.setBytes(&params, length: MemoryLayout<GridParams>.stride, index: 1)
        encoder.setTexture(texture, index: 0)
        let group = 8
        let groups = (grid.side + group - 1) / group
        encoder.dispatchThreadgroups(MTLSize(width: groups, height: groups, depth: 1),
                                     threadsPerThreadgroup: MTLSize(width: group, height: group, depth: 1))
        encoder.endEncoding()
        commands.commit()
        return try MeshResource(from: mesh)
    }

    private func makeGrid(_ grid: GridMesh, depthScale: Float) throws -> LowLevelMesh {
        var descriptor = LowLevelMesh.Descriptor()
        descriptor.vertexAttributes = [
            .init(semantic: .position, format: .float3, offset: MemoryLayout<GridVertex>.offset(of: \.position)!),
            .init(semantic: .normal, format: .float3, offset: MemoryLayout<GridVertex>.offset(of: \.normal)!),
            .init(semantic: .uv0, format: .float2, offset: MemoryLayout<GridVertex>.offset(of: \.uv)!),
        ]
        descriptor.vertexLayouts = [.init(bufferIndex: 0, bufferStride: MemoryLayout<GridVertex>.stride)]
        descriptor.vertexCapacity = grid.vertexCount
        descriptor.indexCapacity = grid.indexCount
        descriptor.indexType = .uint32

        let mesh = try LowLevelMesh(descriptor: descriptor)
        mesh.withUnsafeMutableIndices { buffer in
            _ = buffer.bindMemory(to: UInt32.self).update(fromContentsOf: grid.indices())
        }
        // The bounds include the full depth, or the photo would vanish at some angles.
        let half = grid.size / 2
        let bounds = BoundingBox(min: [-half.x, -half.y, 0], max: [half.x, half.y, depthScale])
        mesh.parts.replaceAll([.init(indexCount: grid.indexCount, topology: .triangle, bounds: bounds)])
        return mesh
    }

    /// 16-bit normalised, because every Apple GPU can filter it. Not all of them can filter 32-bit floats.
    private func depthTexture(_ depth: DepthMap, device: MTLDevice) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r16Unorm, width: depth.width, height: depth.height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        depth.values.withUnsafeBytes { bytes in
            texture.replace(region: MTLRegionMake2D(0, 0, depth.width, depth.height), mipmapLevel: 0,
                            withBytes: bytes.baseAddress!, bytesPerRow: depth.width * 2)
        }
        return texture
    }
}
