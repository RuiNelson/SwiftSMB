import Dispatch

/// How many blocks of a transfer are in flight at once.
///
/// The number adapts to the connection. It starts low and grows while blocks are answered quickly, so that a
/// round trip to a distant server is spent on several blocks. It shrinks when they take long: the link is full then,
/// and
/// more blocks in flight would only make a cancellation, or another operation on the connection, wait for them.
struct SMBBlockWindow {
    /// The most bytes in flight.
    static let maximumByteCount: FileSize = 16 * 1024 * 1024

    /// The most blocks in flight, whatever their size.
    static let maximumBlockCount = 32

    /// A block answered within this many nanoseconds lets the window grow.
    static let quickAnswer: UInt64 = 500_000_000

    /// A block that takes longer than this many nanoseconds makes the window shrink.
    static let slowAnswer: UInt64 = 1_000_000_000

    /// The most blocks this window lets in flight.
    let limit: Int

    /// The blocks that may be in flight now.
    private(set) var depth: Int

    /// Creates the window of a transfer in blocks of `blockSize` bytes, or one that sends each block only after the
    /// previous one was answered.
    init(blockSize: FileSize, oneAtATime: Bool = false) {
        let fitting = Int(clamping: Self.maximumByteCount / max(blockSize, 1))
        limit = oneAtATime ? 1 : max(2, min(fitting, Self.maximumBlockCount))
        depth = min(2, limit)
    }

    /// Adapts the window to how long a block took to be answered.
    mutating func recordAnswer(afterNanoseconds duration: UInt64) {
        if duration < Self.quickAnswer {
            depth = min(depth * 2, limit)
        }
        else if duration > Self.slowAnswer {
            depth = max(depth / 2, 1)
        }
    }
}

private enum SMBBlockEvent<Block: Sendable, Output: Sendable>: Sendable {
    case produced(Result<Block?, any Error>)
    case processed(index: Int, Result<Output, any Error>, nanoseconds: UInt64)
}

/// Processes the blocks of a transfer with several in flight, and consumes the results one by one in block order.
///
/// Blocks are produced one at a time, and only while the window has room, so at most a window of them is held in
/// memory.
/// Results are consumed as they come, without waiting for the next block to be produced.
///
/// The first failure in block order ends the transfer. The blocks still in flight are cancelled then, and this returns
/// only after their tasks have ended.
///
/// - Parameters:
///   - window: How many blocks may be in flight.
///   - produce: Returns the block with the given index, or `nil` after the last one.
///   - process: Sends one block to the server or fetches it. Runs concurrently for several blocks.
///   - consume: Receives each result. Returns `false` to end the transfer early.
func withOrderedBlocks<Block: Sendable, Output: Sendable>(
    window initialWindow: SMBBlockWindow,
    produce: @escaping @Sendable (Int) async throws -> Block?,
    process: @escaping @Sendable (Block) async throws -> Output,
    consume: (Output) async throws -> Bool
) async throws {
    typealias Event = SMBBlockEvent<Block, Output>

    do {
        try await withThrowingTaskGroup(of: Event.self) { group in
            var window = initialWindow
            var produced = 0
            var consumed = 0
            var isProducing = false
            var isExhausted = false
            var productionError: any Error?
            var results: [Int: Result<Output, any Error>] = [:]

            while true {
                while let result = results.removeValue(forKey: consumed) {
                    try Task.checkCancellation()
                    let output: Output
                    do {
                        output = try result.get()
                    }
                    catch SMBMisuseError.clientUsedAfterClosing {
                        // The block may have found the connection already torn down by the failure of a later one,
                        // which tells what really happened.
                        group.cancelAll()
                        throw await rootCause(amongRemaining: &group, results: results)
                            ?? SMBMisuseError.clientUsedAfterClosing
                    }
                    consumed += 1
                    guard try await consume(output) else {
                        group.cancelAll()
                        return
                    }
                }

                if !isExhausted, !isProducing, produced - consumed < window.depth {
                    isProducing = true
                    let index = produced
                    group.addTask {
                        do {
                            return try await .produced(.success(produce(index)))
                        }
                        catch {
                            return .produced(.failure(error))
                        }
                    }
                }

                if isExhausted, consumed == produced {
                    if let productionError {
                        throw productionError
                    }
                    return
                }

                guard let event = try await group.next() else { return }
                switch event {
                case let .produced(.success(block?)):
                    isProducing = false
                    let index = produced
                    produced += 1
                    group.addTask {
                        let start = DispatchTime.now().uptimeNanoseconds
                        // A connection that broke under one block is not the caller's misuse for the next.
                        let result: Result<Output, any Error> = await SMBMisuseScope.$assertsOnMisuse.withValue(false) {
                            do {
                                return try await .success(process(block))
                            }
                            catch {
                                return .failure(error)
                            }
                        }
                        let duration = DispatchTime.now().uptimeNanoseconds - start
                        return .processed(index: index, result, nanoseconds: duration)
                    }

                case .produced(.success(nil)):
                    isProducing = false
                    isExhausted = true

                case let .produced(.failure(error)):
                    isProducing = false
                    isExhausted = true
                    productionError = error

                case let .processed(index, result, nanoseconds):
                    results[index] = result
                    if case .failure = result {
                        isExhausted = true
                    }
                    else {
                        window.recordAnswer(afterNanoseconds: nanoseconds)
                    }
                }
            }
        }
    }
    catch let error as SMBMisuseError {
        try smbMisuse(error)
    }
}

/// The first error, among those of the blocks still running or waiting to be consumed, that is not a consequence of
/// another one.
private func rootCause(
    amongRemaining group: inout ThrowingTaskGroup<SMBBlockEvent<some Sendable, some Sendable>, any Error>,
    results: [Int: Result<some Sendable, any Error>]
) async -> any Error? {
    func isCause(_ error: any Error) -> Bool {
        !(error is SMBMisuseError) && !(error is CancellationError)
    }
    for case let .failure(error) in results.values where isCause(error) {
        return error
    }
    while let event = try? await group.next() {
        if case let .processed(_, .failure(error), _) = event, isCause(error) {
            return error
        }
    }
    return nil
}
