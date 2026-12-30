@testable import SwiftSMB
import Foundation
import Testing

@Suite("Block window")
struct BlockWindowTests {
    private struct Failure: Error, Equatable {
        let index: Int
    }

    /// Counts the blocks being processed at once.
    private actor Gauge {
        private var running = 0
        private(set) var peak = 0
        private(set) var started = 0

        func enter() {
            running += 1
            started += 1
            peak = max(peak, running)
        }

        func leave() {
            running -= 1
        }
    }

    // MARK: Depth

    @Test("the window holds at most 16 MiB and 32 blocks", arguments: [
        (FileSize(2 * 1024 * 1024), 8),
        (FileSize(8 * 1024 * 1024), 2),
        (FileSize(64 * 1024 * 1024), 2),
        (FileSize(65536), 32),
        (FileSize(1), 32),
    ])
    func limits(blockSize: FileSize, limit: Int) {
        #expect(SMBBlockWindow(blockSize: blockSize).limit == limit)
    }

    @Test("quick answers widen the window up to its limit, and slow ones narrow it down to one block")
    func adaptsToTheConnection() {
        var window = SMBBlockWindow(blockSize: 2 * 1024 * 1024)
        #expect(window.depth == 2)
        var depths: [Int] = []
        for _ in 0 ..< 4 {
            window.recordAnswer(afterNanoseconds: 1_000_000)
            depths.append(window.depth)
        }
        #expect(depths == [4, 8, 8, 8])
        window.recordAnswer(afterNanoseconds: 700_000_000)
        #expect(window.depth == 8)
        for _ in 0 ..< 5 {
            window.recordAnswer(afterNanoseconds: 2_000_000_000)
        }
        #expect(window.depth == 1)
    }

    @Test("a window of one block at a time never widens")
    func oneAtATime() {
        var window = SMBBlockWindow(blockSize: 65536, oneAtATime: true)
        window.recordAnswer(afterNanoseconds: 1)
        #expect(window.depth == 1)
    }

    // MARK: Order

    @Test("results arrive in block order although blocks finish in any, and never more than the window are running")
    func keepsOrder() async throws {
        let gauge = Gauge()
        var consumed: [Int] = []
        try await withOrderedBlocks(window: SMBBlockWindow(blockSize: 4 * 1024 * 1024)) { index in
            index < 40 ? index : nil
        } process: { block in
            await gauge.enter()
            try await Task.sleep(nanoseconds: UInt64((block * 7) % 5) * 1_000_000)
            await gauge.leave()
            return block
        } consume: { block in
            consumed.append(block)
            return true
        }
        #expect(consumed == Array(0 ..< 40))
        let peak = await gauge.peak
        #expect(peak > 1)
        #expect(peak <= 4)
    }

    @Test("one block at a time really is one at a time")
    func serialWindow() async throws {
        let gauge = Gauge()
        try await withOrderedBlocks(window: SMBBlockWindow(blockSize: 1, oneAtATime: true)) { index in
            index < 10 ? index : nil
        } process: { (_: Int) in
            await gauge.enter()
            await Task.yield()
            await gauge.leave()
        } consume: { true }
        await #expect(gauge.peak == 1)
    }

    @Test("a result is consumed without waiting for the next block to be produced")
    func consumesWhileProducing() async throws {
        // The second block is only produced once the first result was consumed.
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let gate = SMBTestGate(stream)
        var consumed = 0
        try await withOrderedBlocks(window: SMBBlockWindow(blockSize: 65536)) { index in
            guard index < 2 else { return nil }
            if index == 1 {
                await gate.wait()
            }
            return index
        } process: { (block: Int) in
            block
        } consume: { _ in
            consumed += 1
            continuation.yield()
            return true
        }
        #expect(consumed == 2)
    }

    // MARK: Ending early

    @Test("consume can end the transfer")
    func stopsEarly() async throws {
        let gauge = Gauge()
        var consumed = 0
        try await withOrderedBlocks(window: SMBBlockWindow(blockSize: 4 * 1024 * 1024)) { $0 } process: { block in
            await gauge.enter()
            await gauge.leave()
            return block
        } consume: { (_: Int) in
            consumed += 1
            return consumed < 3
        }
        #expect(consumed == 3)
        await #expect(gauge.started <= 3 + 4)
    }

    @Test("the first failure in block order is thrown after the results before it, and no block outlives the call")
    func throwsFirstFailure() async throws {
        let gauge = Gauge()
        var consumed: [Int] = []
        await #expect(throws: Failure(index: 2)) {
            try await withOrderedBlocks(window: SMBBlockWindow(blockSize: 4 * 1024 * 1024)) { $0 } process: { block in
                await gauge.enter()
                // The third fails long after the fourth.
                try? await Task.sleep(nanoseconds: block == 2 ? 20_000_000 : 1_000_000)
                await gauge.leave()
                guard block < 2 else { throw Failure(index: block) }
                return block
            } consume: { (block: Int) in
                consumed.append(block)
                return true
            }
        }
        #expect(consumed == [0, 1])
        let started = await gauge.started
        try await Task.sleep(nanoseconds: 30_000_000)
        await #expect(gauge.started == started)
    }

    @Test("a connection torn down by a later block reports that block's error, not a misuse")
    func reportsRootCause() async throws {
        // The first block fails once the second, whose error explains it, is running.
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let gate = SMBTestGate(stream)
        await #expect(throws: Failure(index: 1)) {
            try await withOrderedBlocks(window: SMBBlockWindow(blockSize: 65536)) { index in
                index < 2 ? index : nil
            } process: { (block: Int) -> Int in
                if block == 0 {
                    await gate.wait()
                    try smbMisuse(.clientUsedAfterClosing)
                }
                continuation.yield()
                try? await Task.sleep(nanoseconds: 10_000_000)
                throw Failure(index: block)
            } consume: { (_: Int) in true }
        }
    }

    @Test("a client closed under a transfer is still a misuse")
    func reportsMisuse() async throws {
        await SMBMisuseScope.$assertsOnMisuse.withValue(false) {
            await #expect(throws: SMBMisuseError.clientUsedAfterClosing) {
                try await withOrderedBlocks(window: SMBBlockWindow(blockSize: 65536)) { index in
                    index < 5 ? index : nil
                } process: { (_: Int) -> Int in
                    try smbMisuse(.clientUsedAfterClosing)
                } consume: { (_: Int) in true }
            }
        }
    }

    @Test("a failure to produce a block is thrown after the blocks before it")
    func productionFailure() async throws {
        var consumed = 0
        await #expect(throws: Failure(index: 3)) {
            try await withOrderedBlocks(window: SMBBlockWindow(blockSize: 65536)) { index in
                guard index < 3 else { throw Failure(index: index) }
                return index
            } process: { (block: Int) in block } consume: { _ in
                consumed += 1
                return true
            }
        }
        #expect(consumed == 3)
    }

    @Test("cancelling the task ends the transfer")
    func cancellation() async throws {
        let task = Task {
            try await withOrderedBlocks(window: SMBBlockWindow(blockSize: 65536)) { $0 } process: { (block: Int) in
                try await Task.sleep(nanoseconds: 1_000_000)
                return block
            } consume: { _ in true }
        }
        try await Task.sleep(nanoseconds: 10_000_000)
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}

/// Lets a task wait for an element of a stream.
private actor SMBTestGate {
    private let stream: AsyncStream<Void>

    init(_ stream: AsyncStream<Void>) {
        self.stream = stream
    }

    func wait() async {
        for await _ in stream {
            return
        }
    }
}
