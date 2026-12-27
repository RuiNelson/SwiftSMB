@testable import SwiftSMB
import Foundation
import Testing

@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBPublicAPIIntegrationTests {
    @Test("connection timeout can be changed after connect")
    func connectionTimeoutCanBeChangedAfterConnect() async throws {
        let connection = try await SMBClient(SMBLocation(host: testServerHost), share: TestShare.public)
        defer { try? await connection.close() }

        try await connection.setTimeout(45)
        await #expect(try Bridge.timeout(context: connection.requireContext()) == 45)

        try await connection.setTimeout(-1)
        await #expect(try Bridge.timeout(context: connection.requireContext()) == 0)

        try await connection.setTimeout(Int.max)
        await #expect(try Bridge.timeout(context: connection.requireContext()) == Int32.max)
    }

    @Test("negotiated dialect kind matches raw negotiated dialect")
    func negotiatedDialectKindMatchesRawNegotiatedDialect() async throws {
        let connection = try await SMBClient(SMBLocation(host: testServerHost), share: TestShare.public)
        defer { try? await connection.close() }

        let dialectKind = try await connection.negotiatedDialectKind

        if case .unknown = dialectKind {
            Issue.record("Expected a known negotiated dialect, got raw value \(dialectKind.rawValue)")
        }
    }

    @Test("connection timeout throws after disconnect")
    func connectionTimeoutThrowsAfterDisconnect() async throws {
        let connection = try await SMBClient(SMBLocation(host: testServerHost), share: TestShare.public)
        try await connection.close()

        await #expect(throws: SMBError.operationRequestedAfterConnectionClosed) {
            try await connection.setTimeout(30)
        }
    }

    @Test("server GUID is exposed as a native UUID")
    func serverGUIDIsExposedAsNativeUUID() async throws {
        let connection = try await SMBClient(SMBLocation(host: testServerHost), share: TestShare.public)
        defer { try? await connection.close() }

        await #expect(try connection.serverGUID != UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)))
    }

    @Test("default configuration keeps command timeouts disabled after connect")
    func defaultConfigurationKeepsCommandTimeoutsDisabledAfterConnect() async throws {
        let connection = try await SMBClient(SMBLocation(host: testServerHost), share: TestShare.public)
        defer { try? await connection.close() }

        // The connect deadline applied while connecting must not leak into command timeouts.
        #expect(try await Bridge.timeout(context: connection.requireContext()) == 0)
    }

    @Test("fork opens an independent connection with the same credentials")
    func forkOpensAnIndependentConnectionWithTheSameCredentials() async throws {
        // The private share rejects connections without credentials, so the fork must reuse them.
        let connection = try await SMBClient(
            SMBLocation(host: testServerHost),
            share: TestShare.private,
            credentials: SMBCredentials(user: TestCredentials.user, password: TestCredentials.password)
        )
        defer { try? await connection.close() }

        let fork = try await connection.fork()
        defer { try? await fork.close() }

        #expect(fork.server == connection.server)
        #expect(fork.share == connection.share)
        let sessionID = try await connection.sessionID
        let forkSessionID = try await fork.sessionID
        #expect(forkSessionID != sessionID)

        let path = uniquePath("fork")
        let contents = Data("forked".utf8)
        try await connection.dumpToFile(contents, path: path)
        defer { try? await fork.deleteFile(path: path) }
        #expect(try await fork.loadFile(path: path) == contents)

        try await connection.close()
        #expect(!fork.closed)
        _ = try await fork.latency
    }

    @Test(
        "fork prefers the block sizes the server accepted over the configured one",
        arguments: [nil, 4096, 1 << 30] as [Int?]
    )
    func forkPrefersTheBlockSizesTheServerAccepted(transferBlockSize: Int?) async throws {
        let connection = try await SMBClient(
            SMBLocation(host: testServerHost),
            share: TestShare.public,
            configuration: SMBConfiguration(transferBlockSize: transferBlockSize)
        )
        defer { try? await connection.close() }

        let fork = try await connection.fork()
        defer { try? await fork.close() }

        let acceptedReadBlockSize = try await connection.acceptedReadBlockSize
        let acceptedWriteBlockSize = try await connection.acceptedWriteBlockSize
        let expectedBlockSize = max(acceptedReadBlockSize, acceptedWriteBlockSize)
        #expect(fork.configuration.transferBlockSize == expectedBlockSize)
        #expect(try await fork.acceptedReadBlockSize == acceptedReadBlockSize)
        #expect(try await fork.acceptedWriteBlockSize == acceptedWriteBlockSize)
    }

    @Test("fork inherits the command timeout in effect")
    func forkInheritsTheCommandTimeoutInEffect() async throws {
        let connection = try await SMBClient(
            SMBLocation(host: testServerHost),
            share: TestShare.public,
            configuration: SMBConfiguration(timeout: 30)
        )
        defer { try? await connection.close() }

        try await connection.setTimeout(45)
        let fork = try await connection.fork()
        defer { try? await fork.close() }

        #expect(fork.configuration.timeout == 45)
        #expect(try await Bridge.timeout(context: fork.requireContext()) == 45)
    }

    @Test("fork keeps the rest of the configuration")
    func forkKeepsTheRestOfTheConfiguration() async throws {
        let configuration = SMBConfiguration(dialect: .anySMB3, encryption: .disabled)
        let connection = try await SMBClient(
            SMBLocation(host: testServerHost),
            share: TestShare.public,
            configuration: configuration
        )
        defer { try? await connection.close() }

        let fork = try await connection.fork()
        defer { try? await fork.close() }

        var expectedConfiguration = configuration
        expectedConfiguration.transferBlockSize = try await connection.acceptedReadBlockSize
        #expect(fork.configuration == expectedConfiguration)
        #expect(try await fork.negotiatedDialectKind == connection.negotiatedDialectKind)
    }

    @Test("fork throws after disconnect")
    func forkThrowsAfterDisconnect() async throws {
        let connection = try await SMBClient(SMBLocation(host: testServerHost), share: TestShare.public)
        try await connection.close()

        await #expect(throws: SMBError.operationRequestedAfterConnectionClosed) {
            try await connection.fork()
        }
    }
}
