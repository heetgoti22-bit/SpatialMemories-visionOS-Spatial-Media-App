import MemoryCore
import SwiftUI
import UniformTypeIdentifiers

/// All photos, grouped by event.
struct GridView: View {
    let events: [MemoryEvent]
    /// The photo is `nil` when the whole event should open.
    let openInSpace: (MemoryEvent.ID, PhotoItem.ID?) -> Void
    let standInside: (MemoryEvent.ID) -> Void

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                ForEach(events) { event in
                    Section {
                        ForEach(event.items) { item in
                            Button { openInSpace(event.id, item.id) } label: { ThumbnailView(item: item) }
                                .buttonStyle(.plain)
                                .buttonBorderShape(.roundedRectangle(radius: 12))
                        }
                    } header: {
                        EventHeader(event: event) { openInSpace(event.id, nil) } standInside: { standInside(event.id) }
                    }
                }
            }
            .padding()
        }
    }
}

struct EventHeader: View {
    let event: MemoryEvent
    let openInSpace: () -> Void
    let standInside: () -> Void
    @Environment(AppModel.self) private var model
    @State private var isExplaining = false
    @State private var isImporting = false

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(event.title).font(.title3)
                Text(event.items.count == 1 ? "1 item" : "\(event.items.count) items")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer()
            if model.spots[event.id] != nil {
                Button("Stand there again", systemImage: "figure.stand", action: standInside)
                    .tint(.orange)
                    .buttonStyle(.borderedProminent)
            }
            Button("Add 3D scan", systemImage: "cube") { isExplaining = true }
            Button("Open in space", systemImage: "visionpro", action: openInSpace)
        }
        .padding(.top, 16)
        .alert("Add a 3D scan", isPresented: $isExplaining) {
            Button("Choose file") { isImporting = true }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Choose a 3D scan of an object from this event, saved as a USDZ file. "
                 + "It then stands next to the photos when you open the event in space.")
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.usdz]) { result in
            do {
                // A photo ID survives re-grouping, an event ID may not.
                try model.objects.add(result.get(), photoID: event.keyItemID)
            } catch {
                model.errorMessage = "The 3D object could not be added. \(error.localizedDescription)"
            }
        }
    }
}

struct ThumbnailView: View {
    let item: PhotoItem
    var side: CGFloat = 140
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .frame(width: side, height: side)
        .overlay(alignment: .bottomTrailing) {
            if item.isVideo || item.isSpatial {
                Image(systemName: item.isSpatial ? "view.3d" : "play.fill")
                    .font(.caption)
                    .padding(6)
                    .background(.black.opacity(0.5), in: .circle)
                    .padding(6)
            }
        }
        .clipShape(.rect(cornerRadius: 12))
        .contentShape(.hoverEffect, .rect(cornerRadius: 12))
        .hoverEffect()
        .accessibilityElement()
        .accessibilityLabel(item.spokenLabel)
        // Scrolling away cancels the request.
        .task(id: item.id) {
            image = await PhotoLoader.image(id: item.id, side: PhotoLoader.thumbnailSide)
        }
    }
}

extension PhotoItem {
    var spokenLabel: String {
        let kind = isSpatial ? (isVideo ? "Spatial video" : "Spatial photo") : (isVideo ? "Video" : "Photo")
        return "\(kind), \(date.formatted(date: .long, time: .shortened))"
    }
}
