import SwiftUI

@main
struct SpatialMemoriesApp: App {
    @State private var model = AppModel()

    init() {
        CardComponent.registerComponent()
        CardLODComponent.registerComponent()
        ShotComponent.registerComponent()
        CardLODSystem.registerSystem()
    }

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
                .environment(model)
        }

        WindowGroup(id: "lab") {
            LabView()
                .environment(model)
        }
        .defaultSize(width: 620, height: 760)

        ImmersiveSpace(id: "memories") {
            MemoriesSpaceView(model: model)
                .environment(model)
        }
        // Never switched to full: a style that changes while the space is opening can leave it black.
        // A place from the photos has its own surroundings, which cover the room.
        .immersionStyle(selection: .constant(.mixed), in: .mixed)
    }
}
