import XCTest
@testable import MemoryCore

final class MeasurementTests: XCTestCase {
    func testMedianAndPercentile() {
        XCTAssertNil(Statistics.median([]))
        XCTAssertEqual(Statistics.median([3, 1, 2]), 2)
        XCTAssertEqual(Statistics.median([4, 1, 2, 3]), 2.5)
        XCTAssertEqual(Statistics.percentile(1, of: [1, 9]), 9)
    }

    func testCSVQuoting() {
        XCTAssertEqual(CSV.row(["a", "b,c", "say \"hi\"", "x\ny"]), "a,\"b,c\",\"say \"\"hi\"\"\",\"x\ny\"")
    }

    func testStudyOrderIsBalanced() {
        let orders = (1...6).map { StudyPlan.order(of: ["arc", "wall", "stack"], participant: $0) }
        XCTAssertEqual(Set(orders).count, 6)
        for design in ["arc", "wall", "stack"] {
            XCTAssertEqual(orders.filter { $0.last == design }.count, 2)
        }
        XCTAssertEqual(StudyPlan.order(of: ["arc", "wall", "stack"], participant: 7), orders[0])
    }

    func testBoundedConcurrency() async throws {
        actor Meter {
            var running = 0, peak = 0
            func enter() { running += 1; peak = max(peak, running) }
            func leave() { running -= 1 }
        }
        let meter = Meter()
        var results: [Int: Int] = [:]
        try await forEachConcurrently(Array(0..<40), limit: 4) { n in
            await meter.enter()
            try? await Task.sleep(for: .milliseconds(2))
            await meter.leave()
            return n * n
        } receive: { input, output in
            results[input] = output
        }
        XCTAssertEqual(results, Dictionary(uniqueKeysWithValues: (0..<40).map { ($0, $0 * $0) }))
        let peak = await meter.peak
        XCTAssertLessThanOrEqual(peak, 4)
        XCTAssertGreaterThan(peak, 1)
    }

    func testBoundedConcurrencyStopsWhenCancelled() async {
        let task = Task {
            var received = 0
            try await forEachConcurrently(Array(0..<1000), limit: 2) { _ in
                try? await Task.sleep(for: .milliseconds(5))
            } receive: { _, _ in received += 1 }
            return received
        }
        task.cancel()
        let result = await task.result
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
    }
}
