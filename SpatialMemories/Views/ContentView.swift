import MemoryCore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    @Environment(\.openURL) private var openURL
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
                    ToolbarItemGroup(placement: .bottomOrnament) {
                        if let progress = model.indexingProgress {
                            ProgressView("Grouping your photos", value: progress).frame(width: 220)
                        }
                        ForEach(MediaFilter.allCases) { filter in
                            Toggle(title(of: filter), isOn: Binding { model.filter == filter && !model.showsOnlyPlaces } set: { _ in model.filter = filter })
                                .toggleStyle(.button)
                        }
                        if !model.spots.isEmpty {
                            Toggle("Stand there again (\(model.spots.count))", systemImage: "figure.stand", isOn: $model.showsOnlyPlaces)
                                .toggleStyle(.button)
                                .labelStyle(.titleAndIcon)
                        }
                    }
                }
        }
        .sheet(isPresented: $isShowingSettings) { SettingsView() }
        .alert("Something went wrong", isPresented: Binding { model.errorMessage != nil } set: { _ in model.errorMessage = nil }) {
        } message: {
            Text(model.errorMessage ?? "")
        }
        .onAppear {
            model.isMainWindowOpen = true
            model.start()
        }
        .onDisappear { model.isMainWindowOpen = false }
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
            let events = model.showsOnlyPlaces ? model.events.filter { model.spots[$0.id] != nil }
                : model.filter.apply(to: model.events)
            if events.isEmpty {
                emptyLibrary
            } else if model.usesUIKitGrid {
                PhotoCollectionView(events: events) { event, photo in Task { await enterSpace(eventID: event, photoID: photo) } }
            } else {
                GridView(events: events) { event, photo in
                    Task { await enterSpace(eventID: event, photoID: photo) }
                } standInside: { event in
                    Task { await enterSpace(eventID: event, isStanding: true) }
                }
            }
        }
    }

    private var emptyLibrary: some View {
        switch model.filter {
        case .all:
            ContentUnavailableView("No photos yet", systemImage: "photo.stack",
                                   description: Text("Photos you add to your library appear here."))
        case .videos:
            ContentUnavailableView("No videos", systemImage: "video",
                                   description: Text("Videos you add to your library appear here."))
        case .spatial:
            ContentUnavailableView("No spatial photos or videos", systemImage: "view.3d",
                                   description: Text("Spatial photos and videos look 3D. You can take them with "
                                                     + "Apple Vision Pro, or with iPhone 15 Pro and later."))
        }
    }

    private func title(of filter: MediaFilter) -> String {
        let count = model.events.reduce(0) { $0 + $1.items.count(where: filter.matches) }
        return switch filter {
        case .all: "All (\(count))"
        case .videos: "Videos (\(count))"
        case .spatial: "Spatial (\(count))"
        }
    }

    /// Without a photo, the space shows the whole event. Without an event, it shows all of them.
    private func enterSpace(eventID: MemoryEvent.ID? = nil, photoID: PhotoItem.ID? = nil,
                            isStanding: Bool = false) async {
        model.focusedEventID = eventID
        model.requestedPhotoID = photoID
        model.isStandingRequested = isStanding
        guard !model.isImmersiveSpaceOpen else { return }
        switch await openImmersiveSpace(id: "memories") {
        case .opened: break // MemoriesSpaceView reports that it is open.
        case .error: model.errorMessage = "The space could not be opened."
        default: break
        }
    }
}
