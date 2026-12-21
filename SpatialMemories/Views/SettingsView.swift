import LayoutKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section("In the space") {
                    Picker("Layout", selection: $model.layoutStyle) {
                        ForEach(LayoutStyle.allCases) { Text($0.title).tag($0) }
                    }
                }
                Section {
                    Toggle("Place names", isOn: $model.usesPlaceNames)
                } header: { Text("Privacy") } footer: {
                    Text("Photos and videos never leave your devices. To name places, the coordinates of an event "
                         + "are sent to Apple. Turn this off to keep those private too; events then only show dates.")
                }
                if model.isLimited {
                    Section { Text("You shared only some photos. You can share more in the Settings app.") }
                }
                Section {
                    LabeledContent("Depth model", value: DepthService.isModelInstalled ? "Installed" : "Not in this build")
                    Toggle("Use the UIKit grid", isOn: $model.usesUIKitGrid)
                    Button("Open Lab") {
                        openWindow(id: "lab")
                        dismiss()
                    }
                } header: { Text("Development") } footer: {
                    Text("Depth by Depth Anything V2 Small, Apache License 2.0.")
                }
            }
            .navigationTitle("Settings")
            .toolbar { Button("Done") { dismiss() } }
        }
        .frame(width: 520, height: 600)
    }
}
