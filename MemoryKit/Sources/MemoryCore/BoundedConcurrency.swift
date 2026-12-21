/// Runs `work` for every input with at most `limit` tasks alive, and hands each result to
/// `receive` as it finishes. Results arrive in completion order. Stops early when cancelled.
public func forEachConcurrently<Input: Sendable, Output: Sendable>(
    _ inputs: [Input],
    limit: Int,
    isolation: isolated (any Actor)? = #isolation,
    work: @escaping @Sendable (Input) async -> Output,
    receive: (Input, Output) async throws -> Void
) async throws {
    try await withThrowingTaskGroup(of: (Input, Output).self) { group in
        var pending = inputs.makeIterator()
        for _ in 0..<max(1, limit) {
            guard let input = pending.next() else { break }
            group.addTask { (input, await work(input)) }
        }
        while let (input, output) = try await group.next() {
            try Task.checkCancellation()
            try await receive(input, output)
            if let next = pending.next() {
                group.addTask { (next, await work(next)) }
            }
        }
    }
}
