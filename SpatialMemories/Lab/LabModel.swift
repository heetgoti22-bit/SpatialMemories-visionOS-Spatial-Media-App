import Foundation
import LayoutKit
import MemoryCore
import Observation
import PlaybackKit
import UIKit

/// Takes the measurements the project claims, and writes each one to `measurements.csv` in Documents.
@MainActor
@Observable
final class LabModel {
    struct StressRequest: Equatable {
        var cardCount: Int
        /// The unoptimised version: 2048 px pictures decoded on the main actor, one mesh per card.
        var isNaive: Bool
        var seconds = 60.0
        let id = UUID()
    }

    var playbackMode = StartTimeLog.Mode.preloaded
    private(set) var startTimes = StartTimeLog()
    var stressRequest: StressRequest?
    private(set) var stressResult: String?
    private(set) var indexingResult: String?
    private(set) var pinsExpected = 0
    private(set) var pinsRestored = 0
    private(set) var depthStatus: String?
    var errorMessage: String?

    static let fileName = "measurements.csv"

    func recordStart(milliseconds: Double, mode: StartTimeLog.Mode) {
        startTimes.record(milliseconds: milliseconds, mode: mode)
        record(metric: "Video start, \(mode.rawValue)", value: milliseconds, unit: "ms", note: "one tap")
    }

    func resetStartTimes() { startTimes.reset() }

    func recordIndexing(total: Int, indexed: Int, events: Int, duration: Duration) {
        let seconds = duration.milliseconds / 1000
        let kind = indexed == 0 ? "cached run" : "\(indexed) new"
        indexingResult = "\(total) items, \(events) events, \(kind): \(seconds.formatted(.number.precision(.fractionLength(1)))) s"
        record(metric: "Indexing", value: seconds, unit: "s", note: "\(total) items, \(events) events, \(kind)")
    }

    func beginPinCheck(expected: Int) {
        pinsExpected = expected
        pinsRestored = 0
    }

    func pinRestored() { pinsRestored += 1 }

    func recordPins() {
        record(metric: "Pins restored", value: Double(pinsRestored), unit: "pins", note: "of \(pinsExpected)")
    }

    func measureDepth(_ depth: DepthService, photoIDs: [String]) async {
        depthStatus = "Measuring…"
        do {
            let times = try await depth.benchmark(photoIDs: photoIDs)
            guard let median = Statistics.median(times) else {
                depthStatus = "There are not enough photos. At least 6 are needed."
                return
            }
            depthStatus = "Median \(median.formatted(.number.precision(.fractionLength(1)))) ms over \(times.count) photos"
            record(metric: "Depth inference, median", value: median, unit: "ms", note: "\(times.count) photos after 5 warm-ups")
        } catch {
            depthStatus = error.localizedDescription
        }
    }

    func finishStress(_ request: StressRequest, frameTimes: [Double], memoryMB: Double) {
        guard stressRequest == request else { return }
        stressRequest = nil
        guard let p95 = Statistics.percentile(0.95, of: frameTimes), !frameTimes.isEmpty else { return }
        let rate = Double(frameTimes.count) / frameTimes.reduce(0, +)
        let version = request.isNaive ? "before" : "after"
        let note = "\(request.cardCount) cards + 1 video, \(version), \(Int(request.seconds)) s"
        record(metric: "Update rate", value: rate, unit: "per second", note: note)
        record(metric: "Update interval, 95th percentile", value: p95 * 1000, unit: "ms", note: note)
        record(metric: "App memory", value: memoryMB, unit: "MB", note: note)
        stressResult = "\(note): \(rate.formatted(.number.precision(.fractionLength(1)))) updates per second, "
            + "95% within \((p95 * 1000).formatted(.number.precision(.fractionLength(1)))) ms, \(Int(memoryMB)) MB"
    }

    func record(metric: String, value: Double, unit: String, note: String) {
        let row = CSV.row([Date.now.ISO8601Format(), Self.device, Self.build, metric,
                           String(format: "%.2f", value), unit, note])
        save(row, header: "date,device,build,metric,value,unit,note", to: Self.fileName)
    }

    func save(_ row: String, header: String, to file: String) {
        do {
            try AppFiles.appendRow(row, header: header, to: file)
        } catch {
            errorMessage = "The result could not be saved. \(error.localizedDescription)"
        }
    }

    static var device: String {
        #if targetEnvironment(simulator)
        "Simulator (not a valid timing)"
        #else
        "\(UIDevice.current.model), \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
        #endif
    }

    static var build: String {
        #if DEBUG
        "Debug"
        #else
        "Release"
        #endif
    }

    /// The same figure as Xcode's memory gauge.
    static var memoryFootprintMB: Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }
}
