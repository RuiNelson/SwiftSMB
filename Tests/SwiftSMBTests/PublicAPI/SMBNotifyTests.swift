import Foundation
import SwiftSMB
import Testing

struct SMBNotifyPublicAPITests {
    @Test("notify options and filters compose") func notifyOptionsAndFiltersCompose() {
        let options: SMBNotifyOptions = [.recursive]
        let filter: SMBNotifyFilter = [.fileName, .directoryName, .lastWrite]

        #expect(options.contains(.recursive))
        #expect(filter.contains(.fileName))
        #expect(filter.contains(.directoryName))
        #expect(filter.contains(.lastWrite))
        #expect(!filter.contains(.security))
    }

    @Test("notify change exposes action and name") func notifyChangeExposesActionAndName() {
        let change = SMBNotifyChange(action: .added, name: "new.txt")

        #expect(change.action == .added)
        #expect(change.name == "new.txt")
    }
}

@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBNotifyIntegrationTests {
    @Test("watchDirectory reports file changes")
    func watchDirectoryReportsFileChanges() async throws {
        let watcherConnection = try await publicNotifyConnection()
        let writerConnection = try await publicNotifyConnection()
        defer { try? await watcherConnection.close() }
        defer { try? await writerConnection.close() }

        let root = uniquePath("notify")
        let file = root + "/created.txt"
        try await writerConnection.createDirectory(path: root)
        defer { try? await writerConnection.delete(path: root) }

        let watcher = try await watcherConnection.watchDirectory(path: root, filter: [.fileName, .lastWrite])
        defer { watcher.cancel() }

        try await writerConnection.dumpToFile(Data("hello".utf8), path: file)

        let changes = try await firstBatch(from: watcher)
        #expect(changes?.contains { $0.name.hasSuffix("created.txt") } == true)
    }

    @Test("watchDirectory cancellation ends iteration normally")
    func watchDirectoryCancellationEndsIterationNormally() async throws {
        let connection = try await publicNotifyConnection()
        defer { try? await connection.close() }

        let root = uniquePath("notify-cancel")
        try await connection.createDirectory(path: root)
        defer { try? await connection.delete(path: root) }

        let watcher = try await connection.watchDirectory(path: root)
        let iteration = Task {
            var batches = 0
            for try await _ in watcher {
                batches += 1
            }
            return batches
        }

        watcher.cancel()
        #expect(try await withTimeout(seconds: 5) { try await iteration.value } == 0)
    }

    @Test("cancelling the iterating task cancels the watcher")
    func cancellingIteratingTaskCancelsWatcher() async throws {
        let connection = try await publicNotifyConnection()
        defer { try? await connection.close() }

        let root = uniquePath("notify-task-cancel")
        try await connection.createDirectory(path: root)
        defer { try? await connection.delete(path: root) }

        let watcher = try await connection.watchDirectory(path: root)
        let iteration = Task {
            for try await _ in watcher {
            }
        }

        iteration.cancel()
        try await withTimeout(seconds: 5) { try await iteration.value }
    }

    @Test("disconnect ends watcher iteration normally")
    func disconnectEndsWatcherIterationNormally() async throws {
        let setupConnection = try await publicNotifyConnection()
        defer { try? await setupConnection.close() }

        let root = uniquePath("notify-disconnect")
        try await setupConnection.createDirectory(path: root)
        defer { try? await setupConnection.delete(path: root) }

        let connection = try await publicNotifyConnection()
        let watcher = try await connection.watchDirectory(path: root)
        let iteration = Task {
            for try await _ in watcher {
            }
        }

        try await connection.close()
        try await withTimeout(seconds: 5) { try await iteration.value }
    }

    @Test("an idle watcher does not delay other operations on its connection")
    func idleWatcherDoesNotDelayOtherOperations() async throws {
        let connection = try await publicNotifyConnection()
        defer { try? await connection.close() }

        let root = uniquePath("notify-idle")
        try await connection.createDirectory(path: root)
        defer { try? await connection.delete(path: root) }

        let watcher = try await connection.watchDirectory(path: root)
        defer { watcher.cancel() }

        let start = Date()
        for _ in 0 ..< 40 {
            _ = try await connection.latency
        }
        // Holding the queue in a 50 ms poll made each request wait behind the watcher (about 2 seconds here).
        #expect(Date().timeIntervalSince(start) < 1.0)
    }

    @Test("a watcher outlives the connection's command timeout")
    func watcherOutlivesCommandTimeout() async throws {
        // Set the timeout after connecting: libsmb2 checks the connect deadline against whole wall-clock seconds, so a
        // 1-second connection window can expire almost immediately.
        let watcherConnection = try await publicNotifyConnection()
        try await watcherConnection.setTimeout(1)
        let writerConnection = try await publicNotifyConnection()
        defer { try? await watcherConnection.close() }
        defer { try? await writerConnection.close() }

        let root = uniquePath("notify-timeout")
        try await writerConnection.createDirectory(path: root)
        defer { try? await writerConnection.delete(path: root) }

        let watcher = try await watcherConnection.watchDirectory(path: root, filter: [.fileName])
        defer { watcher.cancel() }

        // Stay idle past the 1-second command timeout; the pending notify request used to fail with STATUS_IO_TIMEOUT.
        try await Task.sleep(nanoseconds: 2_500_000_000)
        try await writerConnection.dumpToFile(Data("late".utf8), path: root + "/late.txt")

        let changes = try await firstBatch(from: watcher)
        #expect(changes?.contains { $0.name.hasSuffix("late.txt") } == true)
    }

    @Test("a connection keeps working after its watcher is cancelled")
    func connectionKeepsWorkingAfterWatcherCancellation() async throws {
        let connection = try await publicNotifyConnection()
        defer { try? await connection.close() }

        let root = uniquePath("notify-reuse")
        try await connection.createDirectory(path: root)
        defer { try? await connection.delete(path: root) }

        for index in 0 ..< 5 {
            let watcher = try await connection.watchDirectory(path: root)
            let iteration = Task {
                for try await _ in watcher {
                }
            }
            try await connection.dumpToFile(Data("\(index)".utf8), path: root + "/file-\(index).txt")
            watcher.cancel()
            try await withTimeout(seconds: 5) { try await iteration.value }
        }

        // The cancelled requests complete when their directory handles close; their replies must not disturb later
        // operations.
        #expect(try await connection.listDirectory(path: root).count(where: { $0.name.hasPrefix("file-") }) == 5)
    }

    @Test("an active watcher does not retain its connection after setup completes")
    func releasingConnectionWithActiveWatcherEndsIteration() async throws {
        let setupConnection = try await publicNotifyConnection()
        defer { try? await setupConnection.close() }

        let root = uniquePath("notify-release")
        try await setupConnection.createDirectory(path: root)
        defer { try? await setupConnection.delete(path: root) }

        var connection: SMBClient? = try await publicNotifyConnection()
        weak let observedConnection = connection
        let watcher = try await connection!.watchDirectory(path: root)
        let iteration = Task {
            for try await _ in watcher {
            }
        }

        connection = nil
        // The notification loop inherits the task-local operation scope used to create it. A finished scope must
        // release the connection even while the watcher and its iterator keep that loop alive.
        #expect(observedConnection == nil)
        try await withTimeout(seconds: 5) { try await iteration.value }
    }
}

/// Returns the first change batch reported by `watcher`, or `nil` if the watcher stops first.
private func firstBatch(from watcher: SMBNotifyWatcher) async throws -> [SMBNotifyChange]? {
    try await withTimeout(seconds: 5) {
        var iterator = watcher.makeAsyncIterator()
        return try await iterator.next()
    }
}

private func publicNotifyConnection() async throws -> SMBClient {
    try await SMBClient(
        SMBLocation(host: testServerHost),
        share: TestShare.public
    )
}
