import ARKit
import LayoutKit
import MemoryCore
import Observation
import RealityKit
import SwiftUI

/// Owns every entity in the immersive space.
///
/// `sync()` compares what should be visible with what is, and only touches the difference.
@MainActor
@Observable
final class MemorySpaceController {
    private struct Entry {
        let key: String
        let role: CardComponent.Role
        let photoID: String
        let label: String
        let isVideo: Bool
    }

    private(set) var pager = Pager(count: 0, pageSize: 1)
    private(set) var isItemOpen = false
    private(set) var isVideoOpen = false
    var message: String?
    let videos = VideoStage()
    let vantage = VantageStage()

    @ObservationIgnored let root = Entity()
    @ObservationIgnored let controlsAnchor = Entity()
    @ObservationIgnored let wristAnchor = Entity()
    @ObservationIgnored let stage = Entity()
    @ObservationIgnored var reduceMotion = false

    @ObservationIgnored private let model: AppModel
    @ObservationIgnored private let registry = MemoryContentRegistry.standard
    @ObservationIgnored private var world: WorldService?
    @ObservationIgnored private let cardsRoot = Entity()
    @ObservationIgnored private let pinsRoot = Entity()
    @ObservationIgnored private let objectsRoot = Entity()
    /// Darkens the room while one photo or video is open, like a cinema.
    @ObservationIgnored private let backdrop = Entity()
    @ObservationIgnored private var cards: [String: ModelEntity] = [:]
    @ObservationIgnored private var pinnedCards: [UUID: ModelEntity] = [:]
    @ObservationIgnored private var pins = PinStore.load(from: AppFiles.pins)
    @ObservationIgnored private var isRoomDark = false
    @ObservationIgnored private var stackFront = 0
    /// Everything is placed relative to this, so it suits sitting and standing.
    @ObservationIgnored private var eyeHeight: Float = 1.4
    /// A card that has only just appeared ignores an animated move, so the first correction is made at once.
    @ObservationIgnored private var movesAtOnce = false
    @ObservationIgnored private var shownList: String?
    @ObservationIgnored private var draggedCard: Entity?
    @ObservationIgnored private var dragOffset = SIMD3<Float>.zero
    @ObservationIgnored private var openTask: Task<Void, Never>?
    @ObservationIgnored private var preloadTask: Task<Void, Never>?
    @ObservationIgnored private var objectsTask: Task<Void, Never>?

    private static let sharp = CardLODComponent.Detail.high

    init(model: AppModel) {
        self.model = model
        root.name = "memoriesRoot"
        for child in [cardsRoot, pinsRoot, objectsRoot, stage, vantage.root, controlsAnchor, wristAnchor] { root.addChild(child) }
        addBackdrop()
        placeFurniture()
        // Tilted up towards the eyes, like a desk.
        controlsAnchor.orientation = simd_quatf(angle: -.pi / 9, axis: [1, 0, 0])
        wristAnchor.isEnabled = false
        videos.onStart = { [lab = model.lab] mode, milliseconds in
            lab.recordStart(milliseconds: milliseconds, mode: mode)
        }
    }

    // MARK: Opening and closing the space

    func start() async {
        model.lab.beginPinCheck(expected: pins.photoIDs.count)
        let world = WorldService()
        self.world = world
        world.onAnchorFound = { [weak self] in self?.anchorFound($0, transform: $1) }
        world.onAnchorRemoved = { [weak self] in self?.removePinnedCard($0) }
        world.onPlanesChanged = { [weak self] in
            guard let self, self.model.layoutStyle == .wall else { return }
            self.sync()
        }
        world.onWristMoved = { [weak self] transform in
            guard let self else { return }
            let isVisible = transform != nil && self.isVideoOpen
            if self.wristAnchor.isEnabled != isVisible { self.wristAnchor.isEnabled = isVisible }
            if isVisible, let transform { self.wristAnchor.setTransformMatrix(transform, relativeTo: nil) }
        }
        sync()
        do {
            try await world.start()
        } catch {
            message = "Pinning is unavailable. \(error.localizedDescription)"
        }
        await adjustToEyeHeight()
    }

    /// The open photo or video, and the controls just below it. Both stay within easy view.
    private func placeFurniture() {
        stage.position = [0, eyeHeight + 0.1, -0.95]
        controlsAnchor.position = [0, eyeHeight - 0.36, -1]
    }

    /// Head tracking needs a moment to start, so this tries for up to two seconds.
    private func adjustToEyeHeight() async {
        for _ in 0..<20 {
            if let height = world?.headHeight {
                eyeHeight = min(max(height, 0.8), 2)
                placeFurniture()
                vantage.setEyeHeight(eyeHeight)
                movesAtOnce = true
                sync()
                movesAtOnce = false
                return
            }
            guard (try? await Task.sleep(for: .milliseconds(100))) != nil else { return }
        }
    }

    func stop() {
        leaveSpot()
        openTask?.cancel()
        preloadTask?.cancel()
        objectsTask?.cancel()
        videos.shutDown()
        world?.stop()
        world = nil
    }

    // MARK: Cards

    private var focusedEvent: MemoryEvent? { model.event(id: model.focusedEventID) }

    /// Everything the current list holds, before paging. Pinned memories live on their wall instead.
    private func entries() -> [Entry] {
        let pinned = Set(pins.photoIDs.filter { pinnedCards[$0.key] != nil }.values)
        if let event = focusedEvent {
            return event.items.filter { !pinned.contains($0.id) }.enumerated().map { index, item in
                let date = item.date.formatted(date: .abbreviated, time: .shortened)
                return Entry(key: item.id, role: .item, photoID: item.id,
                             label: "\(item.isVideo ? "Video" : "Photo") \(index + 1) of \(event.items.count), \(date)",
                             isVideo: item.isVideo)
            }
        }
        return model.events.filter { !pinned.contains(model.coverID(of: $0)) }.map { event in
            Entry(key: event.id.uuidString, role: .event, photoID: model.coverID(of: event), label: event.spokenLabel, isVideo: false)
        }
    }

    func sync() {
        let style = model.layoutStyle
        let list = "\(style.rawValue)/\(model.focusedEventID?.uuidString ?? "all")"
        let isNewList = list != shownList
        if isNewList {
            shownList = list
            stackFront = 0
            leaveSpot()
            closeItem()
            preloadVideos()
            showObjects()
        }
        let all = entries()
        pager = Pager(count: all.count, pageSize: style.pageSize, page: isNewList ? 0 : pager.page)
        let visible = Array(all[pager.range])
        let poses = poses(count: visible.count)

        let wanted = Set(zip(visible, poses).compactMap { $1 == nil ? nil : $0.key })
        for (key, card) in cards where !wanted.contains(key) {
            cards[key] = nil
            card.fadeOutAndRemove()
        }
        for (entry, pose) in zip(visible, poses) {
            guard let pose else { continue }
            place(entry, at: Transform(pose))
        }
        updateDetail(order: visible.map(\.key))
        updateVisibility()
        if let photoID = model.requestedPhotoID {
            model.requestedPhotoID = nil
            open(photoID: photoID)
        }
        if model.isStandingRequested, model.isImmersiveSpaceOpen {
            model.isStandingRequested = false
            standInSpot()
        }
    }

    /// The cards step back while something is open in front of them, and everything does inside a spot.
    private func updateVisibility() {
        cardsRoot.isEnabled = !isItemOpen && !vantage.isOpen
        for entity in [pinsRoot, objectsRoot] { entity.isEnabled = !vantage.isOpen }
        darkenRoom(isItemOpen)
    }

    private func addBackdrop() {
        var material = UnlitMaterial(color: .black)
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        material.faceCulling = .front // Seen from inside.
        backdrop.components.set(ModelComponent(mesh: .generateSphere(radius: 20), materials: [material]))
        backdrop.components.set(OpacityComponent(opacity: 0))
        backdrop.isEnabled = false
        root.addChild(backdrop)
    }

    private func darkenRoom(_ isDark: Bool) {
        guard isDark != isRoomDark else { return }
        isRoomDark = isDark
        backdrop.isEnabled = true
        backdrop.fade(to: isDark ? 0.8 : 0, duration: 0.6)
    }

    // MARK: Standing where the photos were taken

    func standInSpot() {
        guard let id = model.focusedEventID, let spots = model.spots[id] else { return }
        closeItem()
        vantage.reduceMotion = reduceMotion
        vantage.open(spots, eyeHeight: eyeHeight)
        updateVisibility()
    }

    func leaveSpot() {
        guard vantage.isOpen else { return }
        vantage.close()
        updateVisibility()
    }

    private func poses(count: Int) -> [CardPose?] {
        switch model.layoutStyle {
        case .arc:
            var arc = ArcLayout()
            arc.height = eyeHeight
            return arc.placements(count: count)
        case .wall:
            return WallLayout().placements(count: count, on: world?.mainWall ?? .virtualWall(height: eyeHeight))
        case .stack:
            var stack = StackLayout()
            stack.height = eyeHeight - 0.05
            return stack.placements(count: count, front: stackFront)
        }
    }

    private func place(_ entry: Entry, at transform: Transform) {
        // The cover can change after indexing; then the card is built again.
        if let card = cards[entry.key], card.components[CardComponent.self]?.photoID == entry.photoID {
            if card.components[CardComponent.self]?.label != entry.label {
                card.components[CardComponent.self]?.label = entry.label
                CardFactory.setAccessibility(on: card, label: entry.label, canPin: true)
            }
            guard card !== draggedCard else { return }
            move(card, to: transform)
            return
        }
        cards[entry.key]?.fadeOutAndRemove()
        let card = CardFactory.makeCard(role: entry.role, photoID: entry.photoID, label: entry.label, isVideo: entry.isVideo)
        card.transform = transform
        card.components.set(OpacityComponent(opacity: 0))
        cardsRoot.addChild(card)
        cards[entry.key] = card
        card.fade(to: 1)
    }

    private func move(_ card: Entity, to transform: Transform) {
        guard card.transform != transform else { return }
        if reduceMotion || movesAtOnce {
            card.transform = transform
        } else {
            card.move(to: transform, relativeTo: card.parent, duration: 0.35, timingFunction: .easeInOut)
        }
    }

    /// In the stack, the front card and its neighbours are sharp. Elsewhere cards are small and stay light.
    private func updateDetail(order: [String]) {
        for (index, key) in order.enumerated() {
            guard let card = cards[key], var lod = card.components[CardLODComponent.self] else { continue }
            let isNear = model.layoutStyle == .stack && !order.isEmpty
                && [0, 1, order.count - 1].contains((index - stackFront + order.count) % order.count)
            let wanted = isNear ? Self.sharp : .low
            guard lod.wanted != wanted else { continue }
            lod.wanted = wanted
            card.components.set(lod)
        }
    }

    func turnPage(by step: Int) {
        pager.go(to: pager.page + step)
        stackFront = 0
        sync()
    }

    func flipStack(by step: Int) {
        let count = pager.range.count
        guard count > 0 else { return }
        stackFront = ((stackFront + step) % count + count) % count
        sync()
    }

    // MARK: Opening memories

    func activate(_ entity: Entity) {
        if entity.components.has(ShotComponent.self) {
            vantage.toggleSelection(of: entity)
            return
        }
        guard let card = entity.components[CardComponent.self] else { return }
        switch card.role {
        case .event:
            focusEvent(containing: card.photoID)
        case .pinned:
            // First tap goes to the event; from there the photo itself can be opened.
            if let event = model.event(containing: card.photoID), event.id != model.focusedEventID {
                focusEvent(containing: card.photoID)
            } else {
                open(photoID: card.photoID)
            }
        case .item:
            if model.layoutStyle == .stack, let front = frontCardID, front != card.photoID {
                flipStack(by: 1)
            } else {
                open(photoID: card.photoID)
            }
        }
    }

    private var frontCardID: String? {
        let visible = Array(entries()[pager.range])
        return visible.indices.contains(stackFront) ? visible[stackFront].photoID : nil
    }

    private func focusEvent(containing photoID: String) {
        model.focusedEventID = model.event(containing: photoID)?.id
        sync()
    }

    func showAllEvents() {
        model.focusedEventID = nil
        sync()
    }

    private func open(photoID: String) {
        guard let item = model.event(containing: photoID)?.items.first(where: { $0.id == photoID }) else { return }
        closeItem()
        isItemOpen = true
        isVideoOpen = item.isVideo
        updateVisibility()
        let context = MemoryContext(depth: model.depth, videos: videos, lab: model.lab)
        openTask = Task {
            do {
                let entity = try await registry.makeEntity(kind: item.isVideo ? .video : .photo,
                                                           source: photoID, context: context)
                guard !Task.isCancelled else { return }
                CardFactory.setAccessibility(on: entity, label: "\(item.isVideo ? "Video" : "Photo"), "
                    + item.date.formatted(date: .long, time: .shortened))
                entity.components.set(OpacityComponent(opacity: 0))
                stage.addChild(entity)
                entity.fade(to: 1)
            } catch {
                guard !Task.isCancelled else { return }
                message = error.localizedDescription
                closeItem()
            }
        }
    }

    func closeItem() {
        openTask?.cancel()
        openTask = nil
        videos.close()
        for entity in Array(stage.children) { entity.fadeOutAndRemove() }
        isItemOpen = false
        isVideoOpen = false
        updateVisibility()
    }

    /// The first two videos of the open event are ready before anyone taps them.
    private func preloadVideos() {
        preloadTask?.cancel()
        guard model.lab.playbackMode == .preloaded, let event = focusedEvent else { return }
        let ids = event.videos.prefix(2).map(\.id)
        preloadTask = Task { await videos.preload(ids) }
    }

    /// 3D scans that belong to the open event stand at the user's right.
    func showObjects() {
        objectsTask?.cancel()
        for object in Array(objectsRoot.children) { object.fadeOutAndRemove() }
        guard let event = focusedEvent else { return }
        let urls = model.objects.objects(for: Set(event.items.map(\.id)))
        guard !urls.isEmpty else { return }
        let context = MemoryContext(depth: model.depth, videos: videos, lab: model.lab)
        objectsTask = Task {
            for (index, url) in urls.enumerated() {
                do {
                    let object = try await registry.makeEntity(kind: .object, source: url.path, context: context)
                    guard !Task.isCancelled else { return }
                    CardFactory.setAccessibility(on: object, label: "3D object from \(event.title)")
                    object.position = [0.55 + Float(index) * 0.3, eyeHeight - 0.3, -0.8]
                    objectsRoot.addChild(object)
                } catch {
                    guard !Task.isCancelled else { return }
                    message = "A 3D object could not be opened. \(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: Dragging and pinning

    /// Both points are in the space of the entity's parent.
    func drag(_ entity: Entity, from start: SIMD3<Float>, to current: SIMD3<Float>) {
        // Photos in a spot hang where they were taken.
        guard !entity.components.has(ShotComponent.self) else { return }
        if draggedCard !== entity {
            draggedCard = entity
            dragOffset = entity.position - start
        }
        entity.position = current + dragOffset
    }

    func endDrag(_ entity: Entity) {
        draggedCard = nil
        // 3D objects stay wherever they are put.
        guard entity.components.has(CardComponent.self) else { return }
        pinToNearestSurface(entity, maxDistance: SurfaceSnapper().maxDistance)
    }

    /// Sticks a card to a wall or table. With none in reach, the card returns to its place in the layout.
    func pinToNearestSurface(_ entity: Entity, maxDistance: Float) {
        guard let card = entity as? ModelEntity, var info = card.components[CardComponent.self] else { return }
        let oldAnchor = pinnedCards.first { $0.value === card }?.key
        var snapper = SurfaceSnapper()
        snapper.maxDistance = maxDistance
        guard let world, world.canPin,
              let pose = snapper.snap(card.position(relativeTo: nil), to: world.surfaces, viewer: world.viewer) else {
            if let oldAnchor { unpin(oldAnchor) } else { sync() }
            return
        }

        // The mapping is saved first, because ARKit can report the anchor before `add` returns.
        let anchor = WorldAnchor(originFromAnchorTransform: Transform(pose).matrix)
        cards = cards.filter { $0.value !== card }
        info.role = .pinned
        card.components.set(info)
        card.setParent(pinsRoot, preservingWorldTransform: true)
        move(card, to: Transform(pose))
        pinnedCards[anchor.id] = card
        pins.pin(photoID: info.photoID, to: anchor.id)
        savePins()
        sync()

        Task {
            do {
                try await world.add(anchor)
                if let oldAnchor { forget(oldAnchor) }
            } catch {
                message = "This memory could not be pinned. \(error.localizedDescription)"
                if let oldAnchor { forget(oldAnchor) }
                unpin(anchor.id)
            }
        }
    }

    /// Takes a memory off the wall and puts it back into the layout.
    private func unpin(_ id: UUID) {
        removePinnedCard(id)
        forget(id)
        sync()
    }

    /// Drops the saved pin and its anchor, but leaves the card alone.
    private func forget(_ id: UUID) {
        pinnedCards[id] = nil
        pins.unpin(anchorID: id)
        savePins()
        Task { [world] in try? await world?.removeAnchor(id: id) }
    }

    private func removePinnedCard(_ id: UUID) {
        pinnedCards.removeValue(forKey: id)?.fadeOutAndRemove()
    }

    private func savePins() {
        do {
            try pins.save(to: AppFiles.pins)
        } catch {
            message = "Pins could not be saved. \(error.localizedDescription)"
        }
    }

    /// Called for pins from earlier launches, and whenever ARKit refines where an anchor is.
    private func anchorFound(_ id: UUID, transform: simd_float4x4) {
        guard let photoID = pins[id] else { return }
        if let card = pinnedCards[id] {
            if card !== draggedCard { card.setTransformMatrix(transform, relativeTo: nil) }
            return
        }
        let label = model.event(containing: photoID).map { "Pinned, \($0.spokenLabel)" } ?? "Pinned memory"
        let card = CardFactory.makeCard(role: .pinned, photoID: photoID, label: label, isVideo: false)
        pinsRoot.addChild(card)
        card.setTransformMatrix(transform, relativeTo: nil)
        pinnedCards[id] = card
        model.lab.pinRestored()
        sync()
    }
}
