import LayoutKit
import MemoryCore
import SwiftUI

/// Guides one study session and logs every task. Participants are only known by number.
struct StudyView: View {
    private static let tasks = ["Find last summer's trip", "Play its video", "Pin one memory to a table"]
    private static let header = "date,participant,position,design,task,seconds,mistakes,comfort,preferred"
    private static let fileName = "user-study.csv"

    @Environment(AppModel.self) private var model
    @State private var participant = 1
    @State private var designIndex = 0
    @State private var taskIndex = 0
    @State private var startedAt: Date?
    @State private var mistakes = 0
    @State private var comfort = 3
    @State private var preferred = LayoutStyle.arc

    private var order: [LayoutStyle] { StudyPlan.order(of: LayoutStyle.allCases, participant: participant) }
    private var isFinished: Bool { designIndex >= order.count }

    var body: some View {
        Form {
            Section {
                Stepper("Participant \(participant)", value: $participant, in: 1...99)
                    .disabled(startedAt != nil)
                    .onChange(of: participant) { restart() }
                Text("Order: " + order.map(\.title).joined(separator: ", "))
            } footer: {
                Text("Ask for permission before recording anything.")
            }
            if isFinished {
                finish
            } else if taskIndex < Self.tasks.count {
                task
            } else {
                rating
            }
            Section {
                ShareLink("Export study results", item: AppFiles.documents.appending(path: Self.fileName))
            }
            if let message = model.lab.errorMessage { Section { Text(message).foregroundStyle(.red) } }
        }
        .navigationTitle("User study")
        .onAppear { if !isFinished { model.layoutStyle = order[designIndex] } }
    }

    private var task: some View {
        Section("\(order[designIndex].title): task \(taskIndex + 1) of \(Self.tasks.count)") {
            Text(Self.tasks[taskIndex]).font(.headline)
            if let startedAt {
                Text(startedAt, style: .timer).monospacedDigit()
                Stepper("Mistakes: \(mistakes)", value: $mistakes, in: 0...50)
                Button("Done") {
                    log(task: Self.tasks[taskIndex], seconds: Date.now.timeIntervalSince(startedAt))
                    self.startedAt = nil
                    mistakes = 0
                    taskIndex += 1
                }
            } else {
                Button("Start task") { startedAt = .now }
            }
        }
    }

    private var rating: some View {
        Section("\(order[designIndex].title): comfort") {
            Stepper("Comfort: \(comfort) of 5", value: $comfort, in: 1...5)
            Text("Ask about neck strain and dizziness. 5 is fully comfortable.").foregroundStyle(.secondary)
            Button("Next") {
                log(task: "Comfort", comfort: comfort)
                comfort = 3
                taskIndex = 0
                designIndex += 1
                if !isFinished { model.layoutStyle = order[designIndex] }
            }
        }
    }

    private var finish: some View {
        Section("Which one did they like best?") {
            Picker("Preferred design", selection: $preferred) {
                ForEach(LayoutStyle.allCases) { Text($0.title).tag($0) }
            }
            Button("Save and start the next participant") {
                log(task: "Preference", preferred: preferred)
                participant += 1
            }
        }
    }

    private func restart() {
        designIndex = 0
        taskIndex = 0
        startedAt = nil
        mistakes = 0
        model.layoutStyle = order[0]
    }

    private func log(task: String, seconds: Double? = nil, comfort: Int? = nil, preferred: LayoutStyle? = nil) {
        let isDesignRow = !isFinished
        let row = CSV.row([
            Date.now.ISO8601Format(), "\(participant)",
            isDesignRow ? "\(designIndex + 1)" : "", isDesignRow ? order[designIndex].rawValue : "", task,
            seconds.map { String(format: "%.1f", $0) } ?? "", seconds == nil ? "" : "\(mistakes)",
            comfort.map(String.init) ?? "", preferred?.rawValue ?? "",
        ])
        model.lab.save(row, header: Self.header, to: Self.fileName)
    }
}
