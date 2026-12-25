import LayoutKit
import RealityKit
import SwiftUI

struct MemoriesSpaceView: View {
    let model: AppModel
    @State private var controller: MemorySpaceController
    @State private var stress: StressScene?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    init(model: AppModel) {
        self.model = model
        _controller = State(initialValue: MemorySpaceController(model: model))
    }

    var body: some View {
        RealityView { content, attachments in
            content.add(controller.root)
            if let panel = attachments.entity(for: "panel") { controller.controlsAnchor.addChild(panel) }
            if let wrist = attachments.entity(for: "wrist") {
                wrist.position = [0, 0.06, 0]
                wrist.components.set(BillboardComponent())
                controller.wristAnchor.addChild(wrist)
            }
            _ = content.subscribe(to: AccessibilityEvents.Activate.self) { event in
                controller.activate(event.entity)
            }
            _ = content.subscribe(to: AccessibilityEvents.CustomAction.self) { event in
                // VoiceOver users cannot drag, so this looks much further for a surface.
                controller.pinToNearestSurface(event.entity, maxDistance: 5)
            }
            _ = content.subscribe(to: SceneEvents.Update.self) { event in
                stress?.frame(event.deltaTime)
            }
        } attachments: {
            Attachment(id: "panel") { SpacePanel(controller: controller) }
            Attachment(id: "wrist") { WristControl(videos: controller.videos) }
        }
        .gesture(
            DragGesture()
                .targetedToAnyEntity()
                .onChanged { value in
                    guard let parent = value.entity.parent else { return }
                    controller.drag(value.entity,
                                    from: value.convert(value.startLocation3D, from: .local, to: parent),
                                    to: value.convert(value.location3D, from: .local, to: parent))
                }
                .onEnded { controller.endDrag($0.entity) }
        )
        .simultaneousGesture(
            SpatialTapGesture()
                .targetedToAnyEntity()
                .onEnded { controller.activate($0.entity) }
        )
        .task { await controller.start() }
        .onAppear {
            model.isImmersiveSpaceOpen = true
            dismissWindow(id: "main")
            controller.reduceMotion = reduceMotion
        }
        .onDisappear {
            stress?.stop()
            // Without this the Lab would go on saying that it is measuring.
            model.lab.stressRequest = nil
            controller.stop()
            model.isImmersiveSpaceOpen = false
            model.focusedEventID = nil
            model.requestedPhotoID = nil
            model.isStandingRequested = false
            if !model.isMainWindowOpen { openWindow(id: "main") }
        }
        .onChange(of: model.events) { controller.sync() }
        .onChange(of: model.spots.mapValues(\.count)) { controller.sync() }
        .onChange(of: model.focusedEventID) { controller.sync() }
        .onChange(of: model.requestedPhotoID) { controller.sync() }
        .onChange(of: model.isStandingRequested) { controller.sync() }
        .onChange(of: model.layoutStyle) { controller.sync() }
        .onChange(of: model.objects.owners) { controller.showObjects() }
        .onChange(of: reduceMotion) { controller.reduceMotion = reduceMotion }
        .onChange(of: scenePhase) { if scenePhase != .active { controller.videos.pause() } }
        .onChange(of: model.lab.stressRequest) { updateStressScene() }
    }

    private func updateStressScene() {
        stress?.stop()
        stress = nil
        controller.root.isEnabled = true
        guard let request = model.lab.stressRequest else { return }
        let scene = StressScene(request: request, items: model.events.flatMap(\.items), lab: model.lab)
        controller.closeItem()
        // Only the stress scene is drawn while it is being measured.
        controller.root.isEnabled = false
        controller.root.parent?.addChild(scene.root)
        stress = scene
        scene.start()
    }
}
