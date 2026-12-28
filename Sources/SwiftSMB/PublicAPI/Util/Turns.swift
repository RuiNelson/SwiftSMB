/// Lets asynchronous operations run one at a time, in the order they asked to.
final class Turns: Sendable {
    private struct State {
        var isTaken = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private let state: Protected<State>

    init(label: String) {
        state = Protected(State(), label: label)
    }

    /// Runs `body` once those that asked before have finished. Cancelling the task does not shorten the wait, so `body`
    /// checks for it.
    nonisolated(nonsending) func take<Value>(_ body: () async throws -> Value) async rethrows -> Value {
        await withCheckedContinuation { continuation in
            let isFree = state.withLock { state in
                guard state.isTaken else {
                    state.isTaken = true
                    return true
                }
                state.waiters.append(continuation)
                return false
            }
            if isFree {
                continuation.resume()
            }
        }
        defer { pass() }
        return try await body()
    }

    /// Hands the turn to the next one waiting.
    private func pass() {
        let next: CheckedContinuation<Void, Never>? = state.withLock { state in
            guard !state.waiters.isEmpty else {
                state.isTaken = false
                return nil
            }
            return state.waiters.removeFirst()
        }
        next?.resume()
    }
}
