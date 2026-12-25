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
        .immersionStyle(selection: .constant(model.isStanding ? .full : .mixed), in: .mixed, .full)
    }
}
