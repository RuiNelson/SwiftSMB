@testable import SwiftSMB
import Foundation
import Testing

@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBPublicAPIIntegrationTests {
    @Test("connection timeout can be changed after connect")
    func connectionTimeoutCanBeChangedAfterConnect() async throws {
        let connection = try await SMBClient(SMBLocation(host: testServerHost), share: TestShare.public)
        defer { try? await connection.close() }

        connection.timeout = 45
        #expect(connection.timeout == 45)
        await #expect(try Bridge.timeout(context: connection.requireContext()) == 45)

        connection.timeout = .infinity
        #expect(connection.timeout == .infinity)
        await #expect(try Bridge.timeout(context: connection.requireContext()) == 0)

        connection.timeout = TimeInterval(Int32.max) * 2
        await #expect(try Bridge.timeout(context: connection.requireContext()) == Int32.max)
    }

    @Test("the negotiated dialect is a known one")
    func negotiatedDialectIsKnown() async throws {
        let connection = try await SMBClient(SMBLocation(host: testServerHost), share: TestShare.public)
        defer { try? await connection.close() }

        let dialect = connection.negotiatedDialect

        if case .unknown = dialect {
            Issue.record("Expected a known negotiated dialect, got raw value \(dialect.rawValue)")
        }
    }

    @Test("connection timeout reports misuse after disconnect")
    func connectionTimeoutAfterDisconnect() async throws {
        let connection = try await SMBClient(SMBLocation(host: testServerHost), share: TestShare.public)
        try await connection.close()

        SMBMisuseScope.$assertsOnMisuse.withValue(false) {
            #expect(connection.timeout == 0)
            connection.timeout = 30
            #expect(connection.timeout == 0)
        }
    }

    @Test("server GUID is exposed as a native UUID")
    func serverGUIDIsExposedAsNativeUUID() async throws {
        let connection = try await SMBClient(SMBLocation(host: testServerHost), share: TestShare.public)
        defer { try? await connection.close() }

        #expect(connection.serverGUID != UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)))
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
        let sessionID = connection.sessionID
        let forkSessionID = fork.sessionID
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
        arguments: [nil, 4096, 1 << 30] as [FileSize?]
    )
    func forkPrefersTheBlockSizesTheServerAccepted(blockSize: FileSize?) async throws {
        let connection = try await SMBClient(
            SMBLocation(host: testServerHost),
            share: TestShare.public,
            configuration: SMBConfiguration(blockSize: blockSize)
        )
        defer { try? await connection.close() }

        let fork = try await connection.fork()
        defer { try? await fork.close() }

        let acceptedReadBlockSize = connection.acceptedReadBlockSize
        let acceptedWriteBlockSize = connection.acceptedWriteBlockSize
        let expectedBlockSize = max(acceptedReadBlockSize, acceptedWriteBlockSize)
        #expect(fork.configuration.blockSize == expectedBlockSize)
        #expect(fork.acceptedReadBlockSize == acceptedReadBlockSize)
        #expect(fork.acceptedWriteBlockSize == acceptedWriteBlockSize)
    }

    @Test("fork inherits the command timeout in effect")
    func forkInheritsTheCommandTimeoutInEffect() async throws {
        let connection = try await SMBClient(
            SMBLocation(host: testServerHost),
            share: TestShare.public,
            configuration: SMBConfiguration(timeout: 30)
        )
        defer { try? await connection.close() }

        connection.timeout = 45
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
        expectedConfiguration.blockSize = connection.acceptedReadBlockSize
        #expect(fork.configuration == expectedConfiguration)
        #expect(fork.negotiatedDialect == connection.negotiatedDialect)
    }

    @Test("fork throws after disconnect")
    func forkThrowsAfterDisconnect() async throws {
        let connection = try await SMBClient(SMBLocation(host: testServerHost), share: TestShare.public)
        try await connection.close()

        await SMBMisuseScope.$assertsOnMisuse.withValue(false) {
            await #expect(throws: SMBMisuseError.clientUsedAfterClosing) {
                try await connection.fork()
            }
        }
    }
}
