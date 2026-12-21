import MemoryCore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    @Environment(\.openURL) private var openURL
    @State private var filter = MediaFilter.all
    @State private var isShowingSettings = false

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            content
                .navigationTitle("Memories")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Settings", systemImage: "gearshape") { isShowingSettings = true }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(model.isImmersiveSpaceOpen ? "Leave space" : "Enter memories",
                               systemImage: "visionpro") {
                            Task {
                                if model.isImmersiveSpaceOpen { await dismissImmersiveSpace() } else { await enterSpace() }
                            }
                        }
                        .disabled(model.events.isEmpty)
                    }
                }
        }
        .ornament(attachmentAnchor: .scene(.bottom)) {
            VStack {
                if let progress = model.indexingProgress {
                    ProgressView("Grouping your photos", value: progress).frame(width: 260)
                }
                Picker("Show", selection: $filter) {
                    Text("All").tag(MediaFilter.all)
                    Text("Videos").tag(MediaFilter.videos)
                    Text("Spatial").tag(MediaFilter.spatial)
                }
                .pickerStyle(.segmented)
                .frame(width: 320)
            }
            .padding()
            .glassBackgroundEffect()
        }
        .sheet(isPresented: $isShowingSettings) { SettingsView() }
        .alert("Something went wrong", isPresented: Binding { model.errorMessage != nil } set: { _ in model.errorMessage = nil }) {
        } message: {
            Text(model.errorMessage ?? "")
        }
        .task { await model.start() }
    }

    @ViewBuilder
    private var content: some View {
        switch model.libraryState {
        case .starting, .loading:
            ProgressView("Loading your library")
        case .denied:
            ContentUnavailableView {
                Label("No access to photos", systemImage: "photo.on.rectangle.angled")
            } description: {
                Text("SpatialMemories needs your photo library to show your memories. Photos stay on this device.")
            } actions: {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
        case .ready:
            let events = filter.apply(to: model.events)
            if events.isEmpty {
                ContentUnavailableView(filter == .all ? "No photos yet" : "Nothing here", systemImage: "photo.stack",
                                       description: Text(filter == .all ? "Photos you add to your library appear here."
                                                         : "No items match this filter."))
            } else if model.usesUIKitGrid {
                PhotoCollectionView(events: events) { id in Task { await enterSpace(eventID: id) } }
            } else {
                GridView(events: events) { id in Task { await enterSpace(eventID: id) } }
            }
        }
    }

    private func enterSpace(eventID: MemoryEvent.ID? = nil) async {
        model.focusedEventID = eventID
        guard !model.isImmersiveSpaceOpen else { return }
        switch await openImmersiveSpace(id: "memories") {
        case .opened: break // MemoriesSpaceView reports that it is open.
        case .error: model.errorMessage = "The space could not be opened."
        default: break
        }
    }
}
