import LayoutKit
import MemoryCore
import RealityKit
import UIKit

/// What a card in the space stands for.
struct CardComponent: Component {
    enum Role { case event, item, pinned }

    var role: Role
    var photoID: String
    var label: String
}

/// Which texture a card has and which one it should have.
struct CardLODComponent: Component {
    enum Detail: Int { case none = 0, low = 512, high = 2048 }

    var assetID: String
    var wanted = Detail.low
    var loaded = Detail.none
    var isLoading = false
}

/// Notices cards whose texture does not match what they need, and starts the swap.
final class CardLODSystem: System {
    private static let query = EntityQuery(where: .has(CardLODComponent.self))
    /// More at once would only compete for memory.
    private static let maxLoads = 6

    init(scene: RealityKit.Scene) {}

    func update(context: SceneUpdateContext) {
        for entity in context.entities(matching: Self.query, updatingSystemWhen: .rendering) {
            guard CardFactory.activeLoads < Self.maxLoads else { return }
            guard let lod = entity.components[CardLODComponent.self],
                  lod.wanted != lod.loaded, !lod.isLoading else { continue }
            // Never load inside update; this only starts a task.
            CardFactory.loadTexture(for: entity)
        }
    }
}

/// Builds photo cards. Cards of the same shape share one mesh, and only their entities hold on to textures.
@MainActor
enum CardFactory {
    /// The most room a card takes. Its shape follows from its picture, so upright photos stay upright.
    static let size = SIMD2<Float>(0.32, 0.24)
    /// Longer pictures, such as panoramas, are cut to this.
    private static let aspects: ClosedRange<CGFloat> = 9.0 / 16...16.0 / 9
    static let mesh = MeshResource.generatePlane(width: size.x, height: size.y, cornerRadius: 0.012)
    private static var meshes: [Int: MeshResource] = [:]
    private(set) static var activeLoads = 0

    /// The card appears at once in grey; its picture follows.
    static func makeCard(role: CardComponent.Role, photoID: String, label: String, isVideo: Bool) -> ModelEntity {
        let card = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: .darkGray)])
        card.components.set(CardComponent(role: role, photoID: photoID, label: label))
        card.components.set(CardLODComponent(assetID: photoID))
        card.components.set(InputTargetComponent())
        card.components.set(HoverEffectComponent())
        card.generateCollisionShapes(recursive: false)
        setAccessibility(on: card, label: label, canPin: true)
        if isVideo { card.addChild(makePlayBadge()) }
        return card
    }

    /// Without a label VoiceOver cannot see an entity at all.
    static func setAccessibility(on entity: Entity, label: String, canPin: Bool = false) {
        var accessibility = AccessibilityComponent()
        accessibility.isAccessibilityElement = true
        accessibility.label = LocalizedStringResource(stringLiteral: label)
        accessibility.traits = [.button]
        accessibility.systemActions = [.activate]
        if canPin { accessibility.customActions = ["Pin to nearest wall or table"] }
        entity.components.set(accessibility)
    }

    static func loadTexture(for entity: Entity) {
        guard var lod = entity.components[CardLODComponent.self] else { return }
        lod.isLoading = true
        entity.components.set(lod)
        activeLoads += 1
        let detail = lod.wanted, id = lod.assetID
        Task { @MainActor [weak entity] in
            defer { activeLoads -= 1 }
            let picture = await texture(id: id, maxPixel: detail.rawValue)
            // The card may have left the scene while its picture was loading.
            guard let entity, var lod = entity.components[CardLODComponent.self] else { return }
            if let picture {
                shape(entity, aspect: picture.aspect)
                setTexture(picture.texture, on: entity)
            }
            lod.isLoading = false
            // A picture that failed to load counts as loaded, or it would be requested on every frame.
            lod.loaded = detail
            entity.components.set(lod)
        }
    }

    /// Decodes and crops away from the main actor.
    private static func texture(id: String, maxPixel: Int) async -> (texture: TextureResource, aspect: CGFloat)? {
        guard var image = await PhotoLoader.image(id: id, side: CGFloat(maxPixel)) else { return nil }
        let own = CGFloat(image.width) / CGFloat(image.height)
        let aspect = min(max(own, aspects.lowerBound), aspects.upperBound)
        if abs(own - aspect) > 0.01 { image = image.croppedToFill(aspect: aspect) }
        guard let texture = try? await TextureResource(image: image, options: .init(semantic: .color)) else { return nil }
        return (texture, aspect)
    }

    /// Gives a card the shape of its picture, as large as fits in `size`.
    private static func shape(_ entity: Entity, aspect: CGFloat) {
        let width = min(size.x, size.y * Float(aspect)), fitted = SIMD2(width, width / Float(aspect))
        let key = Int((aspect * 100).rounded())
        let mesh = meshes[key] ?? .generatePlane(width: fitted.x, height: fitted.y, cornerRadius: 0.012)
        meshes[key] = mesh
        entity.components[ModelComponent.self]?.mesh = mesh
        entity.components.set(CollisionComponent(shapes: [.generateBox(width: fitted.x, height: fitted.y, depth: 0.004)]))
        entity.findEntity(named: badgeName)?.position = badgePosition(on: fitted)
    }

    static func setTexture(_ texture: TextureResource, on entity: Entity) {
        entity.components[ModelComponent.self]?.materials = [photoMaterial(texture)]
    }

    /// Unlit and without tone mapping, so photos keep their own colours.
    static func photoMaterial(_ texture: TextureResource) -> UnlitMaterial {
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = .init(texture: .init(texture))
        return material
    }

    private static let badgeName = "play"

    private static func badgePosition(on size: SIMD2<Float>) -> SIMD3<Float> {
        [size.x / 2 - 0.04, -size.y / 2 + 0.04, 0.004]
    }

    private static let badgeMesh = MeshResource.generatePlane(width: 0.05, height: 0.05, cornerRadius: 0.025)
    private static let badgeTexture: TextureResource? = {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128)).image { _ in
            UIColor.black.setFill()
            UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: 128, height: 128)).fill()
            UIImage(systemName: "play.fill")?.withTintColor(.white)
                .draw(in: CGRect(x: 44, y: 38, width: 48, height: 52))
        }
        return image.cgImage.flatMap { try? TextureResource(image: $0, options: .init(semantic: .color)) }
    }()

    private static func makePlayBadge() -> Entity {
        let material = badgeTexture.map(photoMaterial) ?? UnlitMaterial(color: .white)
        let badge = ModelEntity(mesh: badgeMesh, materials: [material])
        badge.name = badgeName
        badge.position = badgePosition(on: size)
        return badge
    }
}
