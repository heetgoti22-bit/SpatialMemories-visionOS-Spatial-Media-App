import CoreGraphics
import Foundation
import Observation
import RealityKit
import UIKit
import VantageKit

/// A photo that hangs in the direction it was taken.
struct ShotComponent: Component {
    var index: Int
}

/// Rebuilds a place around the user from ordinary photos.
///
/// The photos first go where the phone's compass put them, then slide to where their contents agree.
@MainActor
@Observable
final class VantageStage {
    enum Phase { case closed, gathering, aligning, standing }

    private struct Loaded: Sendable {
        let texture: TextureResource
        let picture: Picture
    }

    private(set) var phase = Phase.closed
    private(set) var spots: [Spot] = []
    private(set) var spotIndex = 0
    /// Where each photo hangs now. `nil` until its picture has loaded.
    private(set) var poses: [ViewPose?] = []
    private(set) var matchedCount = 0
    /// Photos are shown in the order they were taken, up to this many.
    private(set) var shownCount = 0
    private(set) var isReplaying = false
    private(set) var selection: Int?
    /// The heading straight ahead of the user, in radians.
    private(set) var ahead = 0.0
    var showsCompass = true { didSet { compass.isEnabled = showsCompass } }

    var isOpen: Bool { phase != .closed }
    var spot: Spot? { spots.indices.contains(spotIndex) ? spots[spotIndex] : nil }
    var sun: ViewPose? {
        guard let shot = currentShot, let latitude = shot.latitude, let longitude = shot.longitude else { return nil }
        return Sun.pose(at: shot.date, latitude: latitude, longitude: longitude)
    }
    /// The selected photo, or else the latest one shown.
    var currentShot: Shot? {
        guard let spot else { return nil }
        let index = selection ?? max(shownCount, 1) - 1
        return spot.shots.indices.contains(index) ? spot.shots[index] : nil
    }

    @ObservationIgnored let root = Entity()
    @ObservationIgnored var reduceMotion = false
    /// Turned as a whole, so that north can be anywhere in the room.
    @ObservationIgnored private let world = Entity()
    @ObservationIgnored private let compass = Entity()
    @ObservationIgnored private let sunMarker = Entity()
    @ObservationIgnored private var dome: ModelEntity?
    @ObservationIgnored private var photos: [ModelEntity?] = []
    /// Which photo is drawn over which. Higher is in front.
    @ObservationIgnored private var orders: [Int32] = []
    /// Darkens everything behind the selected photo.
    @ObservationIgnored private lazy var shade: ModelEntity = {
        var material = UnlitMaterial(color: .black)
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        let shade = ModelEntity(mesh: Self.domeMesh, materials: [material])
        shade.scale = SIMD3(repeating: Self.shadeRadius / Self.domeRadius)
        shade.components.set(ModelSortGroupComponent(group: Self.sortGroup, order: 999))
        shade.components.set(OpacityComponent(opacity: 0))
        shade.isEnabled = false
        world.addChild(shade)
        return shade
    }()
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var replayTask: Task<Void, Never>?

    /// Far enough for both eyes to see the photos as distant, as the place itself was.
    private static let radius: Float = 10
    private static let domeRadius: Float = 30
    /// Between the selected photo and the others.
    private static let shadeRadius: Float = 9

    init() {
        root.name = "vantage"
        root.isEnabled = false
        root.addChild(world)
        world.addChild(compass)
        compass.addChild(sunMarker)
        CompassRing.build(in: compass, sun: sunMarker)
    }

    func setEyeHeight(_ height: Float) { root.position.y = height }

    func open(_ spots: [Spot], eyeHeight: Float) {
        setEyeHeight(eyeHeight)
        self.spots = spots
        root.isEnabled = true
        show(0)
    }

    func close() {
        task?.cancel()
        replayTask?.cancel()
        clear()
        root.isEnabled = false
        spots = []
        phase = .closed
    }

    func show(_ index: Int) {
        guard spots.indices.contains(index) else { return }
        task?.cancel()
        replayTask?.cancel()
        isReplaying = false
        clear()
        spotIndex = index
        phase = .gathering
        let shots = spots[index].shots
        poses = Array(repeating: nil, count: shots.count)
        photos = Array(repeating: nil, count: shots.count)
        orders = shots.indices.map { Int32($0 + 1) }
        // Start with the first photo ahead: that is what made the user stop here.
        face(shots[0].tag.pose.heading, animated: false)
        compass.components.set(OpacityComponent(opacity: 0))
        task = Task { await build(shots) }
    }

    private func clear() {
        for photo in photos { photo?.removeFromParent() }
        dome?.removeFromParent()
        dome = nil
        photos = []
        orders = []
        poses = []
        shade.isEnabled = false
        shade.components.set(OpacityComponent(opacity: 0))
        selection = nil
        shownCount = 0
        matchedCount = 0
    }

    // MARK: Building the place

    private func build(_ shots: [Shot]) async {
        // Smaller pictures when there are many, to stay within memory.
        // A headset shows about 34 pixels per degree, so a photo 70 degrees wide needs more than 2400.
        // Each step keeps all of a place's textures together below about 700 MB.
        let side: CGFloat = shots.count > 16 ? 2048 : shots.count > 8 ? 3072 : 4032
        var pictures = [Picture?](repeating: nil, count: shots.count)
        do {
            try await forEachShot(shots) { shot in
                await Self.load(shot, side: side)
            } receive: { index, loaded in
                pictures[index] = loaded.picture
                self.hang(shots[index], index: index, count: shots.count, texture: loaded.texture)
            }
            // The compass's own idea of the place stays up long enough to see it is off.
            try await Task.sleep(for: .seconds(reduceMotion ? 0.2 : 1.3))
        } catch { return }

        phase = .aligning
        let known = shots.indices.filter { pictures[$0] != nil }
        let views = known.map { Aligner.View(tag: shots[$0].tag, picture: pictures[$0]!) }
        let result = await Self.align(views)
        guard !Task.isCancelled else { return }

        matchedCount = result.matched.count { $0 }
        for (offset, index) in known.enumerated() {
            poses[index] = result.poses[offset]
            guard let photo = photos[index] else { continue }
            move(photo, to: Self.transform(result.poses[offset], index: index), duration: 1.6)
            setGain(result.gains[offset], of: photo)
            // Photos that fit nowhere stay where the compass put them, behind the ones that do.
            if !result.matched[offset] {
                orders[index] = Int32(index + 1 - shots.count)
                setOrder(orders[index], of: photo)
            }
        }
        let map = await Self.surroundings(views, result)
        guard !Task.isCancelled else { return }
        await showDome(map)
        if let first = poses.first ?? nil { face(first.heading, animated: true) }
        compass.fade(to: 1, duration: 1)
        updateSun()
        phase = .standing
    }

    private func forEachShot(_ shots: [Shot], load: @escaping @Sendable (Shot) async -> Loaded?,
                             receive: (Int, Loaded) -> Void) async throws {
        try await withThrowingTaskGroup(of: (Int, Loaded?).self) { group in
            var next = 0
            func add() {
                guard next < shots.count else { return }
                let index = next, shot = shots[index]
                group.addTask { (index, await load(shot)) }
                next += 1
            }
            for _ in 0..<4 { add() }
            // Hung in the order they were taken, even when a later one loads first.
            var waiting: [Int: Loaded?] = [:], turn = 0
            while let (index, loaded) = try await group.next() {
                try Task.checkCancellation()
                waiting[index] = loaded
                add()
                while let ready = waiting.removeValue(forKey: turn) {
                    if let ready { receive(turn, ready) }
                    turn += 1
                    try await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 130))
                }
            }
        }
    }

    nonisolated private static func load(_ shot: Shot, side: CGFloat) async -> Loaded? {
        guard let image = await PhotoLoader.image(id: shot.id, side: side, mode: .aspectFit),
              let picture = Picture(image), let soft = image.withSoftEdges(maxSide: Int(side)),
              let texture = try? await TextureResource(image: soft, options: .init(semantic: .color)) else { return nil }
        return Loaded(texture: texture, picture: picture)
    }

    nonisolated private static func align(_ views: [Aligner.View]) async -> Aligner.Result { await Aligner().align(views) }

    nonisolated private static func surroundings(_ views: [Aligner.View], _ result: Aligner.Result) async -> CGImage? {
        Surroundings.map(of: views, poses: result.poses, gains: result.gains).cgImage
    }

    /// The photo starts small in front of the user and grows into its place in the view.
    private func hang(_ shot: Shot, index: Int, count: Int, texture: TextureResource) {
        let pose = shot.tag.pose, view = shot.tag.fieldOfView
        guard let mesh = try? MeshResource.photo(PatchMesh(fieldOfView: view, radius: Self.radius)) else { return }
        var material = CardFactory.photoMaterial(texture)
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        let photo = ModelEntity(mesh: mesh, materials: [material])
        photo.components.set(ShotComponent(index: index))
        // See-through surfaces have to be told which one is in front.
        setOrder(orders[index], of: photo)
        photo.components.set(InputTargetComponent())
        let half = SIMD2<Float>(view.tangents) * Self.radius
        photo.components.set(CollisionComponent(shapes: [.generateBox(width: half.x * 2, height: half.y * 2, depth: 0.02)]))
        CardFactory.setAccessibility(on: photo, label: Self.label(shot, index: index, count: count))
        world.addChild(photo)

        let place = Self.transform(pose, index: index)
        if reduceMotion {
            photo.transform = place
        } else {
            var start = place
            start.scale = SIMD3(repeating: 0.02)
            let row = Float(index % 5) - 2
            start.translation = world.convert(position: SIMD3(row * 0.24, 0.05, -1.3), from: root)
            photo.transform = start
            photo.move(to: place, relativeTo: world, duration: 1.1, timingFunction: .easeInOut)
        }
        photo.components.set(OpacityComponent(opacity: 0))
        photo.fade(to: 1, duration: 0.5)
        photos[index] = photo
        poses[index] = pose
        shownCount = index + 1
    }

    /// Later photos hang a little closer, so two never share the same surface.
    private static func transform(_ pose: ViewPose, index: Int, closeness: Float = 1) -> Transform {
        let scale = (1 - Float(index) * 0.002) * closeness
        return Transform(scale: SIMD3(repeating: scale), rotation: simd_quatf(vector: SIMD4<Float>(pose.rotation.vector)),
                         translation: SIMD3<Float>(pose.forward) * radius * scale)
    }

    private static let sortGroup = ModelSortGroup(depthPass: nil)

    private func setOrder(_ order: Int32, of photo: ModelEntity) {
        photo.components.set(ModelSortGroupComponent(group: Self.sortGroup, order: order))
    }

    private func setGain(_ gain: SIMD3<Float>, of photo: ModelEntity) {
        guard var material = photo.model?.materials.first as? UnlitMaterial else { return }
        material.color.tint = UIColor(red: CGFloat(gain.x), green: CGFloat(gain.y), blue: CGFloat(gain.z), alpha: 1)
        photo.model?.materials = [material]
    }

    private func showDome(_ image: CGImage?) async {
        guard let image, let texture = try? await TextureResource(image: image, options: .init(semantic: .color)),
              !Task.isCancelled else { return }
        let dome = ModelEntity(mesh: Self.domeMesh, materials: [CardFactory.photoMaterial(texture)])
        dome.components.set(ModelSortGroupComponent(group: Self.sortGroup, order: -1000))
        dome.components.set(OpacityComponent(opacity: 0))
        world.addChild(dome)
        dome.fade(to: 1, duration: 1.4)
        self.dome = dome
    }

    /// A sphere seen from inside, laid out like the map from `Surroundings`: north in the middle, up at the top.
    private static let domeMesh: MeshResource = {
        let columns = 64, rows = 32
        var positions: [SIMD3<Float>] = [], coordinates: [SIMD2<Float>] = [], indices: [UInt32] = []
        for row in 0...rows {
            for column in 0...columns {
                let u = Double(column) / Double(columns), v = Double(row) / Double(rows)
                positions.append(SIMD3<Float>(ViewPose(heading: (u - 0.5) * 2 * .pi, pitch: (v - 0.5) * .pi).forward) * domeRadius)
                coordinates.append(SIMD2(Float(u), Float(v)))
                guard row < rows, column < columns else { continue }
                let corner = UInt32(row * (columns + 1) + column), above = corner + UInt32(columns + 1)
                indices += [corner, corner + 1, above, above, corner + 1, above + 1]
            }
        }
        var descriptor = MeshDescriptor(name: "surroundings")
        descriptor.positions = MeshBuffer(positions)
        descriptor.textureCoordinates = MeshBuffer(coordinates)
        descriptor.primitives = .triangles(indices)
        return (try? MeshResource.generate(from: [descriptor])) ?? .generateSphere(radius: domeRadius)
    }()

    // MARK: Looking around

    /// Turns the place so that `heading` is straight ahead.
    private func face(_ heading: Double, animated: Bool) {
        ahead = Angle.wrapped(heading)
        var target = world.transform
        target.rotation = simd_quatf(angle: Float(ahead), axis: [0, 1, 0])
        if animated { move(world, to: target, duration: 0.8) } else { world.transform = target }
    }

    /// For anyone who cannot, or would rather not, turn their body.
    func turn(by degrees: Double) { face(ahead + degrees.radians, animated: true) }

    private func move(_ entity: Entity, to transform: Transform, duration: Double) {
        if reduceMotion {
            entity.transform = transform
        } else {
            entity.move(to: transform, relativeTo: entity.parent, duration: duration, timingFunction: .easeInOut)
        }
    }

    // MARK: Going through time

    func setShownCount(_ count: Int) {
        guard phase == .standing else { return }
        shownCount = min(max(count, 1), photos.count)
        select(nil)
        updateOpacity()
        updateSun()
    }

    /// Takes the photos again, one after the other.
    func toggleReplay() {
        replayTask?.cancel()
        guard !isReplaying, phase == .standing else {
            isReplaying = false
            return
        }
        isReplaying = true
        replayTask = Task {
            for count in 1...max(photos.count, 1) {
                setShownCount(count)
                guard (try? await Task.sleep(for: .seconds(0.7))) != nil else { return }
            }
            isReplaying = false
        }
    }

    func toggleSelection(of entity: Entity) {
        guard phase == .standing, let index = entity.components[ShotComponent.self]?.index else { return }
        select(selection == index ? nil : index)
        updateSun()
    }

    /// Brings one photo in front of the others and darkens the rest.
    private func select(_ index: Int?) {
        guard index != selection else { return }
        if let selection { place(selection, isSelected: false) }
        if let index { place(index, isSelected: true) }
        selection = index
        shade.isEnabled = true
        shade.fade(to: index == nil ? 0 : 0.62, duration: 0.35)
    }

    /// Coming closer keeps a photo the same size in the view, since it grows out from the user's eyes. It also gets taps first.
    private func place(_ index: Int, isSelected: Bool) {
        guard let photo = photos[index], let pose = poses[index] else { return }
        setOrder(isSelected ? 1000 : orders[index], of: photo)
        move(photo, to: Self.transform(pose, index: index, closeness: isSelected ? 0.85 : 1), duration: 0.2)
    }

    private func updateOpacity() {
        for (index, photo) in photos.enumerated() {
            guard let photo else { continue }
            let isShown = index < shownCount
            let target: Float = isShown ? 1 : 0
            // Hidden photos must not catch taps meant for the ones behind them.
            if isShown { photo.components.set(InputTargetComponent()) } else { photo.components.remove(InputTargetComponent.self) }
            let now = photo.components[OpacityComponent.self]?.opacity ?? 1
            if now != target { photo.fade(to: target, duration: 0.35) }
        }
    }

    private func updateSun() {
        guard let sun, sun.pitch > -2.0.radians else {
            sunMarker.isEnabled = false
            return
        }
        sunMarker.isEnabled = true
        sunMarker.position = SIMD3<Float>(sun.forward) * CompassRing.sunDistance
        sunMarker.orientation = simd_quatf(angle: Float(-sun.heading), axis: [0, 1, 0])
    }

    private static func label(_ shot: Shot, index: Int, count: Int) -> String {
        "Photo \(index + 1) of \(count), \(shot.localTime), looking \(shot.tag.pose.compassName)"
    }
}

/// Letters and ticks along the horizon, and a ring where the sun stood.
@MainActor
private enum CompassRing {
    static let radius: Float = 7
    static let sunDistance: Float = 6.5
    /// Below the horizon, so the ring does not cross what people usually photograph.
    private static let height: Float = -2.1

    static func build(in parent: Entity, sun: Entity) {
        let faint = UnlitMaterial(color: .white.withAlphaComponent(0.55))
        let line = ModelEntity(mesh: ringMesh(inner: radius - 0.012, outer: radius + 0.012), materials: [faint])
        line.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
        line.position.y = height
        parent.addChild(line)
        for degrees in stride(from: 0, to: 360, by: 10) where degrees % 90 != 0 {
            let length: Float = degrees % 30 == 0 ? 0.34 : 0.16
            let tick = ModelEntity(mesh: .generateBox(width: 0.014, height: 0.004, depth: length), materials: [faint])
            place(tick, heading: Double(degrees).radians)
            parent.addChild(tick)
        }
        for (name, degrees) in [("N", 0.0), ("E", 90), ("S", 180), ("W", 270)] {
            let letter = text(name, size: 0.34, colour: name == "N" ? .systemOrange : .white)
            place(letter, heading: degrees.radians)
            letter.position.y += 0.22
            parent.addChild(letter)
        }
        let ring = ModelEntity(mesh: ringMesh(inner: 0.2, outer: 0.215), materials: [UnlitMaterial(color: .systemYellow)])
        let caption = text("Sun", size: 0.13, colour: .systemYellow)
        caption.position.y = -0.36
        sun.addChild(ring)
        sun.addChild(caption)
        sun.isEnabled = false
    }

    private static func place(_ entity: Entity, heading: Double) {
        let direction = SIMD3<Float>(ViewPose(heading: heading).forward)
        entity.position = direction * radius + [0, height, 0]
        entity.orientation = simd_quatf(angle: Float(-heading), axis: [0, 1, 0])
    }

    /// Centred on its own origin.
    private static func text(_ string: String, size: CGFloat, colour: UIColor) -> Entity {
        let mesh = MeshResource.generateText(string, extrusionDepth: 0.004, font: .systemFont(ofSize: size, weight: .semibold))
        let model = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: colour)])
        model.position = -mesh.bounds.center
        let holder = Entity()
        holder.addChild(model)
        return holder
    }

    private static func ringMesh(inner: Float, outer: Float) -> MeshResource {
        let steps = 180
        var descriptor = MeshDescriptor(name: "ring")
        descriptor.positions = MeshBuffer((0...steps).flatMap { step -> [SIMD3<Float>] in
            let angle = Float(step) / Float(steps) * 2 * .pi
            return [SIMD3(cos(angle), sin(angle), 0) * inner, SIMD3(cos(angle), sin(angle), 0) * outer]
        })
        descriptor.primitives = .triangles((0..<UInt32(steps)).flatMap { step -> [UInt32] in
            let a = step * 2
            return [a, a + 1, a + 2, a + 2, a + 1, a + 3]
        })
        return (try? MeshResource.generate(from: [descriptor])) ?? .generateSphere(radius: outer)
    }
}

extension ViewPose {
    /// "north", "north-east" and so on.
    var compassName: String {
        let names = ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"]
        return names[((Int((heading.degrees / 45).rounded()) % 8) + 8) % 8]
    }
}

private extension MeshResource {
    static func photo(_ patch: PatchMesh) throws -> MeshResource {
        var part = MeshResource.Part(id: "photo", materialIndex: 0)
        part.positions = MeshBuffer(patch.positions)
        part.normals = MeshBuffer(patch.normals)
        part.textureCoordinates = MeshBuffer(patch.textureCoordinates)
        part.triangleIndices = MeshBuffer(patch.indices)
        var contents = MeshResource.Contents()
        contents.models = [MeshResource.Model(id: "photo", parts: [part])]
        contents.instances = [MeshResource.Instance(id: "photo", model: "photo")]
        return try .generate(from: contents)
    }
}

private extension Picture {
    var cgImage: CGImage? {
        var bytes = [UInt8]()
        bytes.reserveCapacity(pixels.count * 4)
        for pixel in pixels {
            let value = (pixel.clamped(lowerBound: .zero, upperBound: .one) * 255).rounded(.toNearestOrEven)
            bytes += [UInt8(value.x), UInt8(value.y), UInt8(value.z), 255]
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

private extension CGImage {
    /// The picture fading out along its edges, so that neighbours run into each other.
    func withSoftEdges(maxSide: Int) -> CGImage? {
        let scale = min(1, CGFloat(maxSide) / CGFloat(max(width, height)))
        let size = CGSize(width: (CGFloat(width) * scale).rounded(), height: (CGFloat(height) * scale).rounded())
        let edge = max(size.width, size.height) * 0.09
        guard let gray = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(origin: .zero, size: size)
        gray.setFillColor(gray: 1, alpha: 1)
        gray.fill(rect)
        // Smooth at both ends of the ramp, and multiplied so the corners become round.
        let stops = stride(from: 0.0, through: 1, by: 0.125).map { CGFloat($0) }
        let colours = stops.map { CGColor(gray: $0 * $0 * (3 - 2 * $0), alpha: 1) } as CFArray
        guard let ramp = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(), colors: colours, locations: stops) else { return nil }
        gray.setBlendMode(.multiply)
        let edges = [(CGPoint.zero, CGPoint(x: edge, y: 0)), (CGPoint(x: size.width, y: 0), CGPoint(x: size.width - edge, y: 0)),
                     (CGPoint.zero, CGPoint(x: 0, y: edge)), (CGPoint(x: 0, y: size.height), CGPoint(x: 0, y: size.height - edge))]
        for (start, end) in edges { gray.drawLinearGradient(ramp, start: start, end: end, options: .drawsAfterEndLocation) }
        guard let mask = gray.makeImage() else { return nil }
        context.clip(to: rect, mask: mask)
        context.draw(self, in: rect)
        return context.makeImage()
    }
}

extension Shot {
    /// The time on the clocks where the photo was taken.
    var localTime: String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        if let zone = tag.utcOffset.flatMap(TimeZone.init(secondsFromGMT:)) { style.timeZone = zone }
        return date.formatted(style)
    }
}
