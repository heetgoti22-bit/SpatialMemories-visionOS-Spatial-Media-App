import LayoutKit
import SwiftUI

/// The control bar that floats in front of the user.
struct SpacePanel: View {
    let controller: MemorySpaceController
    @Environment(AppModel.self) private var model
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace

    private var canStandThere: Bool {
        guard !controller.vantage.isOpen, !controller.isItemOpen, let id = model.focusedEventID else { return false }
        return model.spots[id] != nil
    }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 16) {
            if let message = controller.message {
                HStack {
                    Text(message).font(.callout)
                    Button("Dismiss", systemImage: "xmark") { controller.message = nil }
                        .labelStyle(.iconOnly)
                }
            }
            if controller.vantage.isOpen { VantagePanel(vantage: controller.vantage) }
            if controller.isVideoOpen { PlayerControlsView(videos: controller.videos) }
            // On a row of its own: next to the others it would squeeze their labels.
            if canStandThere {
                Button("Stand there again", systemImage: "figure.stand") { controller.standInSpot() }
                    .tint(.orange)
                    .buttonStyle(.borderedProminent)
            }
            HStack(spacing: 12) {
                if controller.vantage.isOpen {
                    Button("Back to the event", systemImage: "chevron.backward") { controller.leaveSpot() }
                } else if controller.isItemOpen {
                    Button("Close", systemImage: "chevron.backward") { controller.closeItem() }
                } else {
                    if let event = model.event(id: model.focusedEventID) {
                        Button("All events", systemImage: "chevron.backward") { controller.showAllEvents() }
                        Text(event.title).font(.headline).lineLimit(1).frame(maxWidth: 240)
                    }
                    if model.layoutStyle == .stack {
                        Button("Previous memory", systemImage: "arrow.left") { controller.flipStack(by: -1) }
                            .labelStyle(.iconOnly)
                        Button("Next memory", systemImage: "arrow.right") { controller.flipStack(by: 1) }
                            .labelStyle(.iconOnly)
                    }
                    if controller.pager.pageCount > 1 {
                        Button("Previous page", systemImage: "chevron.left") { controller.turnPage(by: -1) }
                            .labelStyle(.iconOnly)
                            .disabled(!controller.pager.hasPrevious)
                        Text("\(controller.pager.page + 1) of \(controller.pager.pageCount)").monospacedDigit()
                            .accessibilityLabel("Page \(controller.pager.page + 1) of \(controller.pager.pageCount)")
                        Button("Next page", systemImage: "chevron.right") { controller.turnPage(by: 1) }
                            .labelStyle(.iconOnly)
                            .disabled(!controller.pager.hasNext)
                    }
                    Picker("Layout", selection: $model.layoutStyle) {
                        ForEach(LayoutStyle.allCases) { Text($0.title).tag($0) }
                    }
                    .fixedSize()
                }
                Button("Leave", systemImage: "xmark") { Task { await dismissImmersiveSpace() } }
            }
            .fixedSize()
        }
        .padding(20)
        .frame(maxWidth: 760)
        .glassBackgroundEffect()
    }
}
