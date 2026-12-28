@testable import SwiftSMB
import Foundation
import Testing

@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBConcurrencyTests {
    /// Connections run on their own queues, so many connects overlap. With a timeout of 0, `smb2_connect_share` failed
    /// a connect whose TCP handshake crossed a wall-clock second boundary, with "Timeout expired and no connection
    /// exists"; `Bridge._connectShare` has a monotonic deadline of its own.
    @Test("the latency leaves out the wait for other operations")
    func latencyOfABusyConnection() async throws {
        let connection = try await windowsShareConnection(share: TestShare.private)
        defer { try? await connection.close() }
        try connection.requireContext().enqueue { Thread.sleep(forTimeInterval: 1) }
        #expect(try await connection.latency < 0.9)
    }

    @Test("many concurrent connects with the default configuration succeed")
    func manyConcurrentConnectsWithDefaultConfigurationSucceed() async throws {
        for _ in 0 ..< 4 {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for _ in 0 ..< 48 {
                    group.addTask {
                        let connection = try await SMBClient(
                            SMBLocation(host: testServerHost),
                            share: TestShare.public
                        )
                        _ = try await connection.latency
                        try await connection.close()
                    }
                }
                try await group.waitForAll()
            }
        }
    }

    /// `disconnect()` used to disconnect, close, and destroy the context in separate queue operations; an operation
    /// that slipped in after the close found no connection and serviced the context forever.
    @Test("disconnect while operations are in flight completes")
    func disconnectWhileOperationsAreInFlightCompletes() async throws {
        let connection = try await SMBClient(SMBLocation(host: testServerHost), share: TestShare.public)
        let path = uniquePath("in-flight") + ".txt"
        try await connection.dumpToFile(Data("in flight".utf8), path: path)

        try await withTimeout(seconds: 20) {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for _ in 0 ..< 16 {
                    group.addTask {
                        await SMBMisuseScope.$assertsOnMisuse.withValue(false) {
                            for _ in 0 ..< 20 {
                                // Each call either succeeds or throws once the connection is closed; it must never
                                // hang.
                                _ = try? await connection.attributes(path: path)
                            }
                        }
                    }
                }
                group.addTask {
                    try await connection.close()
                }
                try await group.waitForAll()
            }
        }

        let cleanup = try await SMBClient(SMBLocation(host: testServerHost), share: TestShare.public)
        try? await cleanup.deleteFile(path: path)
        try? await cleanup.close()
    }
}
