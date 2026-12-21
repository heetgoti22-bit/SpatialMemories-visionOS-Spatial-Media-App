import AVFoundation
import LayoutKit
import MemoryCore
import RealityKit

/// The fixed scene behind every performance number: photo cards on arcs with one video playing.
///
/// The naive version is the honest "before". Both versions show the same cards in the same places.
@MainActor
final class StressScene {
    let root = Entity()

    private let request: LabModel.StressRequest
    private let items: [PhotoItem]
    private let lab: LabModel
    private let videos = VideoStage()
    private var tasks: [Task<Void, Never>] = []
    private var frameTimes: [Double] = []
    private var isMeasuring = false

    init(request: LabModel.StressRequest, items: [PhotoItem], lab: LabModel) {
        self.request = request
        self.items = items
        self.lab = lab
    }

    func start() {
        let photos = items.filter { !$0.isVideo }
        guard !photos.isEmpty else {
            lab.errorMessage = "The stress scene needs photos in the library."
            lab.stressRequest = nil
            return
        }
        // Two arcs, one behind the other.
        let inFront = request.cardCount / 2
        var near = ArcLayout(), far = ArcLayout()
        near.maxPerRow = 25
        near.spanDegrees = 200
        far.maxPerRow = 25
        far.radius = 2.2
        far.spanDegrees = 200
        far.height = 1.5
        let poses = near.placements(count: inFront) + far.placements(count: request.cardCount - inFront)

        if let video = items.first(where: \.isVideo) {
            let screen = Entity()
            screen.position = [0, 1.4, -1.2]
            root.addChild(screen)
            tasks.append(Task { await videos.open(id: video.id, on: screen, mode: .preloaded) })
        }
        tasks.append(Task {
            for (index, pose) in poses.enumerated() {
                guard !Task.isCancelled else { return }
                let id = photos[index % photos.count].id
                let card = request.isNaive ? await naiveCard(id: id)
                    : CardFactory.makeCard(role: .item, photoID: id, label: "Test card", isVideo: false)
                card.transform = Transform(pose)
                root.addChild(card)
            }
            // Let the textures arrive before measuring.
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            isMeasuring = true
            try? await Task.sleep(for: .seconds(request.seconds))
            guard !Task.isCancelled else { return }
            isMeasuring = false
            lab.finishStress(request, frameTimes: frameTimes, memoryMB: LabModel.memoryFootprintMB)
        })
    }

    func stop() {
        tasks.forEach { $0.cancel() }
        videos.shutDown()
        root.removeFromParent()
    }

    func frame(_ seconds: TimeInterval) {
        if isMeasuring { frameTimes.append(seconds) }
    }

    /// Everything the optimised card avoids: a big picture, decoded here on the main actor, and its own mesh.
    private func naiveCard(id: String) async -> ModelEntity {
        let size = CardFactory.size
        let mesh = MeshResource.generatePlane(width: size.x, height: size.y, cornerRadius: 0.012)
        let card = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: .darkGray)])
        if let data = await PhotoLoader.imageData(id: id),
           let image = PhotoLoader.downsampledImage(data: data, maxPixel: 2048),
           let texture = try? await TextureResource(image: image.croppedToFill(aspect: CGFloat(size.x / size.y)),
                                                    options: .init(semantic: .color)) {
            CardFactory.setTexture(texture, on: card)
        }
        return card
    }
}
