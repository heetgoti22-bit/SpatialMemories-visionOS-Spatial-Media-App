import Foundation
import RealityKit

/// One kind of memory that can be opened in the space.
///
/// To add a kind, such as panoramas, conform a type to this and register it.
/// Nothing else in the app has to change.
@MainActor
protocol MemoryContent {
    static var kind: MemoryKind { get }

    /// `source` is a photo ID or a file path, depending on the kind.
    init(source: String, context: MemoryContext)

    /// Builds the content, centred on its own origin and facing +z.
    func makeEntity() async throws -> Entity
}

struct MemoryKind: RawRepresentable, Hashable, Sendable {
    let rawValue: String
}

extension MemoryKind {
    static let photo = MemoryKind(rawValue: "photo")
    static let video = MemoryKind(rawValue: "video")
    static let object = MemoryKind(rawValue: "object")
}

/// What content may use while it is being built.
@MainActor
struct MemoryContext {
    let depth: DepthService
    let videos: VideoStage
    let lab: LabModel
}

enum MemoryContentError: LocalizedError {
    case unknownKind(String), unavailable

    var errorDescription: String? {
        switch self {
        case .unknownKind(let kind): "This app cannot open “\(kind)” memories."
        case .unavailable: "This memory could not be loaded. It may still be in iCloud."
        }
    }
}

/// Finds the type that opens each kind of memory.
@MainActor
struct MemoryContentRegistry {
    private var types: [MemoryKind: any MemoryContent.Type] = [:]

    static let standard: MemoryContentRegistry = {
        var registry = MemoryContentRegistry()
        registry.register(PhotoContent.self)
        registry.register(VideoContent.self)
        registry.register(ObjectContent.self)
        return registry
    }()

    mutating func register(_ type: any MemoryContent.Type) { types[type.kind] = type }

    func makeEntity(kind: MemoryKind, source: String, context: MemoryContext) async throws -> Entity {
        guard let type = types[kind] else { throw MemoryContentError.unknownKind(kind.rawValue) }
        return try await type.init(source: source, context: context).makeEntity()
    }
}

/// A photo that gains depth as soon as the model has looked at it.
struct PhotoContent: MemoryContent {
    static let kind = MemoryKind.photo
    let source: String
    let context: MemoryContext

    /// The longest side in metres.
    private static let maxSide: Float = 0.7

    func makeEntity() async throws -> Entity {
        guard let image = await PhotoLoader.image(id: source, side: 2048, mode: .aspectFit) else {
            throw MemoryContentError.unavailable
        }
        let texture = try await TextureResource(image: image, options: .init(semantic: .color))
        let pixels = SIMD2(Float(image.width), Float(image.height))
        let size = pixels / pixels.max() * Self.maxSide
        let entity = ModelEntity(mesh: .generatePlane(width: size.x, height: size.y),
                                 materials: [CardFactory.photoMaterial(texture)])
        // The flat photo shows straight away and takes its shape when the depth is ready.
        if DepthService.isModelInstalled {
            Task { @MainActor [weak entity, depth = context.depth, source] in
                let version = PhotoLoader.asset(source)?.modificationDate
                guard let map = try? await depth.depth(for: image, id: source, version: version), let entity,
                      let mesh = try? ParallaxRenderer.shared.mesh(depth: map, size: size) else { return }
                entity.model?.mesh = mesh
            }
        }
        return entity
    }
}

/// A flat or spatial video.
struct VideoContent: MemoryContent {
    static let kind = MemoryKind.video
    let source: String
    let context: MemoryContext

    func makeEntity() async throws -> Entity {
        let entity = Entity()
        let screen = Entity()
        entity.addChild(screen)
        // The video's own still covers the wait until the first frame.
        if let still = await PhotoLoader.image(id: source, side: 1024, mode: .aspectFit),
           let texture = try? await TextureResource(image: still, options: .init(semantic: .color)) {
            let width = VideoStage.screenWidth
            let height = width * Float(still.height) / Float(still.width)
            let poster = ModelEntity(mesh: .generatePlane(width: width, height: height),
                                     materials: [CardFactory.photoMaterial(texture)])
            poster.position.z = -0.005
            entity.addChild(poster)
        }
        let mode = context.lab.playbackMode
        Task { @MainActor [videos = context.videos, source] in
            await videos.open(id: source, on: screen, mode: mode)
        }
        return entity
    }
}

/// A 3D scan stored as USDZ.
struct ObjectContent: MemoryContent {
    static let kind = MemoryKind.object
    let source: String
    let context: MemoryContext

    /// The longest side in metres.
    private static let maxSide: Float = 0.25

    func makeEntity() async throws -> Entity {
        let model = try await Entity(contentsOf: URL(fileURLWithPath: source))
        let bounds = model.visualBounds(relativeTo: nil)
        let longest = bounds.extents.max()
        guard longest > 0 else { throw MemoryContentError.unavailable }
        let holder = Entity()
        model.scale *= Self.maxSide / longest
        model.position = -bounds.center * Self.maxSide / longest
        model.components.set(GroundingShadowComponent(castsShadow: true))
        holder.addChild(model)
        let box = ShapeResource.generateBox(size: bounds.extents * Self.maxSide / longest)
        holder.components.set(CollisionComponent(shapes: [box]))
        holder.components.set(InputTargetComponent())
        holder.components.set(HoverEffectComponent())
        return holder
    }
}
