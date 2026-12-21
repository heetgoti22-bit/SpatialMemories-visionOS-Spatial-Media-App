import PlaybackKit
import SwiftUI

/// Where the project's numbers are measured and the user study is run.
struct LabView: View {
    @Environment(AppModel.self) private var model
    @State private var cardCount = 100

    var body: some View {
        @Bindable var lab = model.lab
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Device", value: LabModel.device)
                    LabeledContent("Build", value: LabModel.build)
                    ShareLink("Export measurements", item: AppFiles.documents.appending(path: LabModel.fileName))
                } footer: {
                    Text("Only numbers from a headset in a Release build count.")
                }

                Section {
                    LabeledContent("Last run", value: lab.indexingResult ?? "Not measured")
                    NavigationLink("Check event grouping") { EventReviewView() }
                } header: { Text("Library") }

                Section {
                    Picker("Player", selection: $lab.playbackMode) {
                        Text("New player per tap (before)").tag(StartTimeLog.Mode.naive)
                        Text("Prepared players (after)").tag(StartTimeLog.Mode.preloaded)
                    }
                    startRow("Before", .naive)
                    startRow("After", .preloaded)
                    Button("Start over") { lab.resetStartTimes() }
                } header: { Text("Video start time") } footer: {
                    Text("Open the same 10 videos twice in each mode. Every tap is logged.")
                }

                Section {
                    LabeledContent("Result", value: lab.depthStatus ?? "Not measured")
                    Button("Measure 55 photos") {
                        let ids = model.events.flatMap(\.items).filter { !$0.isVideo }.prefix(55).map(\.id)
                        Task { await lab.measureDepth(model.depth, photoIDs: ids) }
                    }
                } header: { Text("Depth model") }

                Section {
                    Picker("Cards", selection: $cardCount) {
                        ForEach([50, 100, 150], id: \.self) { Text("\($0)").tag($0) }
                    }
                    if lab.stressRequest == nil {
                        Button("Measure before (unoptimised)") { runStress(naive: true) }
                        Button("Measure after (optimised)") { runStress(naive: false) }
                    } else {
                        HStack {
                            ProgressView()
                            Text("Measuring for about 70 seconds")
                            Spacer()
                            Button("Stop") { lab.stressRequest = nil }
                        }
                    }
                    LabeledContent("Result", value: lab.stressResult ?? "Not measured")
                } header: { Text("Stress scene") } footer: {
                    Text("Open the space first. Relaunch the app between the two runs so memory starts equal. "
                         + "The update rate is a quick check; take the frame rate from the RealityKit Trace instrument.")
                }

                Section {
                    LabeledContent("Restored", value: "\(lab.pinsRestored) of \(lab.pinsExpected)")
                    Button("Log this result") { lab.recordPins() }.disabled(lab.pinsExpected == 0)
                } header: { Text("Pins") } footer: {
                    Text("Pin 10 memories, quit, relaunch and open the space. Check by eye that each one is where you left it.")
                }

                Section { NavigationLink("User study") { StudyView() } }

                if let message = lab.errorMessage { Section { Text(message).foregroundStyle(.red) } }
            }
            .navigationTitle("Lab")
        }
    }

    private func startRow(_ title: String, _ mode: StartTimeLog.Mode) -> some View {
        let log = model.lab.startTimes
        let value = log.median(mode).map { "Median \(Int($0.rounded())) ms, \(log.count(mode)) taps" }
        return LabeledContent(title, value: value ?? "Not measured")
    }

    private func runStress(naive: Bool) {
        guard model.isImmersiveSpaceOpen else {
            model.lab.errorMessage = "Open the space first."
            return
        }
        model.lab.errorMessage = nil
        model.lab.stressRequest = .init(cardCount: cardCount, isNaive: naive)
    }
}

/// Judges up to 20 events by eye, which gives the clustering precision.
private struct EventReviewView: View {
    private enum Verdict: String, CaseIterable {
        case correct = "One event", mixed = "Mixed", split = "Split too early"
    }

    @Environment(AppModel.self) private var model
    @State private var verdicts: [UUID: Verdict] = [:]
    @State private var sample: [UUID] = []

    var body: some View {
        List {
            Section {
                LabeledContent("Correct", value: verdicts.isEmpty ? "None checked yet"
                    : "\(correct) of \(verdicts.count)")
                Button("Log this result") {
                    model.lab.record(metric: "Clustering precision", value: Double(correct) / Double(verdicts.count) * 100,
                                     unit: "%", note: "\(correct) of \(verdicts.count) events judged by hand")
                }
                .disabled(verdicts.isEmpty)
            }
            ForEach(sample.compactMap { model.event(id: $0) }) { event in
                Section(event.title) {
                    ScrollView(.horizontal) {
                        LazyHStack { ForEach(event.items) { ThumbnailView(item: $0, side: 90) } }
                    }
                    .frame(height: 90)
                    Picker("Verdict", selection: Binding { verdicts[event.id] } set: { verdicts[event.id] = $0 }) {
                        ForEach(Verdict.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                    }
                    .pickerStyle(.segmented)
                }
            }
        }
        .navigationTitle("Event grouping")
        .onAppear {
            if sample.isEmpty { sample = model.events.shuffled().prefix(20).map(\.id) }
        }
    }

    private var correct: Int { verdicts.values.filter { $0 == .correct }.count }
}
