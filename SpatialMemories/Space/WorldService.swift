import ARKit
import LayoutKit
import QuartzCore
import RealityKit

/// Finds walls and tables, keeps world anchors and follows the left wrist.
///
/// A stopped provider cannot run again, so the space makes a new service each time it opens.
/// In the Simulator most of this is unsupported and simply stays empty.
@MainActor
final class WorldService {
    private let session = ARKitSession()
    private let planes = PlaneDetectionProvider(alignments: [.horizontal, .vertical])
    private let world = WorldTrackingProvider()
    private let hands = HandTrackingProvider()
    private var planeAnchors: [UUID: PlaneAnchor] = [:]
    private var tasks: [Task<Void, Never>] = []

    private(set) var canPin = false

    var onAnchorFound: ((UUID, simd_float4x4) -> Void)?
    var onAnchorRemoved: ((UUID) -> Void)?
    var onPlanesChanged: (() -> Void)?
    /// `nil` when the wrist is out of sight.
    var onWristMoved: ((simd_float4x4?) -> Void)?

    func start() async throws {
        let allowed = await session.requestAuthorization(for: [.worldSensing, .handTracking])
        var providers: [any DataProvider] = []
        if WorldTrackingProvider.isSupported { providers.append(world) }
        let canSense = PlaneDetectionProvider.isSupported && allowed[.worldSensing] == .allowed
        if canSense { providers.append(planes) }
        let canTrackHands = HandTrackingProvider.isSupported && allowed[.handTracking] == .allowed
        if canTrackHands { providers.append(hands) }
        guard !providers.isEmpty else { return }

        try await session.run(providers)
        canPin = canSense && WorldTrackingProvider.isSupported
        if canSense { tasks.append(Task { [weak self] in await self?.watchPlanes() }) }
        if WorldTrackingProvider.isSupported { tasks.append(Task { [weak self] in await self?.watchAnchors() }) }
        if canTrackHands { tasks.append(Task { [weak self] in await self?.watchHands() }) }
    }

    func stop() {
        tasks.forEach { $0.cancel() }
        tasks = []
        session.stop()
        canPin = false
    }

    /// Where the user's head is, or a typical standing position when tracking is unavailable.
    var viewer: SIMD3<Float> { head ?? [0, 1.4, 0] }

    /// Metres above the floor, or `nil` until tracking has started.
    var headHeight: Float? { head?.y }

    private var head: SIMD3<Float>? {
        guard world.state == .running,
              let device = world.queryDeviceAnchor(atTimestamp: CACurrentMediaTime()), device.isTracked else { return nil }
        return device.originFromAnchorTransform.translation
    }

    /// Walls and tables only. Floors, ceilings, windows and doors are poor places for photos.
    var surfaces: [Surface] {
        let viewer = viewer
        return planeAnchors.values.compactMap { anchor in
            switch anchor.classification {
            case .floor, .ceiling, .window, .door: return nil
            default: break
            }
            let extent = anchor.geometry.extent
            // The extent's own frame has the plane in x and y, so nothing depends on
            // which axis of the anchor happens to be the normal.
            let frame = anchor.originFromAnchorTransform * extent.anchorFromExtentTransform
            return Surface(kind: anchor.alignment == .vertical ? .wall : .table,
                           center: frame.translation, axisX: frame.axisX, axisY: frame.axisY,
                           extent: SIMD2(extent.width, extent.height), viewer: viewer)
        }
    }

    /// The biggest wall, used by the wall timeline.
    var mainWall: Surface? {
        surfaces.filter { $0.kind == .wall }.max { $0.extent.x * $0.extent.y < $1.extent.x * $1.extent.y }
    }

    func add(_ anchor: WorldAnchor) async throws { try await world.addAnchor(anchor) }
    func removeAnchor(id: UUID) async throws { try await world.removeAnchor(forID: id) }

    private func watchPlanes() async {
        for await update in planes.anchorUpdates {
            let isNew = planeAnchors[update.anchor.id] == nil
            planeAnchors[update.anchor.id] = update.event == .removed ? nil : update.anchor
            if isNew || update.event == .removed { onPlanesChanged?() }
        }
    }

    private func watchAnchors() async {
        for await update in world.anchorUpdates {
            switch update.event {
            case .added, .updated:
                guard update.anchor.isTracked else { continue }
                onAnchorFound?(update.anchor.id, update.anchor.originFromAnchorTransform)
            case .removed:
                onAnchorRemoved?(update.anchor.id)
            }
        }
    }

    // Runs many times a second, so it does nothing but pass on one transform.
    private func watchHands() async {
        for await update in hands.anchorUpdates where update.anchor.chirality == .left {
            let hand = update.anchor
            guard hand.isTracked, let wrist = hand.handSkeleton?.joint(.wrist), wrist.isTracked else {
                onWristMoved?(nil)
                continue
            }
            onWristMoved?(hand.originFromAnchorTransform * wrist.anchorFromJointTransform)
        }
    }
}
