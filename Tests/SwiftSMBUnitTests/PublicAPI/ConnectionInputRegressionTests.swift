@testable import SwiftSMB
import Foundation
import Testing

struct ConnectionInputRegressionTests {
    @Test("SMB URL parsing rejects embedded NUL instead of silently truncating")
    func rejectsNULInURL() {
        #expect(throws: SMBError.invalidArgument(cause: .stringContainsNUL, onOperation: .smb2ParseURL)) {
            try SMBClient.parseURL("smb://server/share\0/hidden")
        }
    }

    @Test("connecting rejects an embedded NUL in the host before reaching the network")
    func rejectsNULInHost() async {
        await #expect(throws: SMBError.invalidArgument(cause: .stringContainsNUL, onOperation: .smb2ConnectShare)) {
            try await SMBClient(SMBLocation(host: "server\0.example"), share: "share")
        }
    }

    @Test("credentials reject embedded NUL characters", arguments: [
        (SMBCredentials(user: "user\0name"), SMBError.InvalidArgumentOperation.smb2SetUser),
        (SMBCredentials(password: "password\0suffix"), .smb2SetPassword),
        (SMBCredentials(domain: "domain\0suffix"), .smb2SetDomain),
        (SMBCredentials(workstation: "workstation\0suffix"), .smb2SetWorkstation),
    ])
    func rejectsNULInCredentials(
        _ credentials: SMBCredentials,
        operation: SMBError.InvalidArgumentOperation
    ) async throws {
        let context = try Bridge.createContext()
        defer { await Bridge.destroyContext(context: context) }

        await #expect(throws: SMBError.invalidArgument(cause: .stringContainsNUL, onOperation: operation)) {
            try await SMBClient.configureCredentials(credentials, server: SMBLocation(host: "server"), on: context)
        }
    }

    @Test("the server domain rejects embedded NUL characters")
    func rejectsNULInServerDomain() async throws {
        let context = try Bridge.createContext()
        defer { await Bridge.destroyContext(context: context) }

        await #expect(throws: SMBError.invalidArgument(cause: .stringContainsNUL, onOperation: .smb2SetDomain)) {
            try await SMBClient.configureCredentials(
                nil,
                server: SMBLocation(host: "server", domain: "domain\0suffix"),
                on: context
            )
        }
    }

    @Test("watcher registration rejects a closed connection")
    func rejectsWatcherRegistrationAfterDisconnect() async throws {
        let context = try Bridge.createContext()
        let connection = SMBClient(
            server: SMBLocation(host: "server"),
            share: "share",
            configuration: SMBConfiguration(),
            credentials: nil,
            context: context,
            maxReadSize: 1024,
            maxWriteSize: 1024
        )
        // Destroying before disconnect lets this unit test mark the public connection closed without a network call.
        await Bridge.destroyContext(context: context)
        try? await connection.close()

        let (_, continuation) = AsyncThrowingStream<[SMBNotifyChange], any Swift.Error>.makeStream()
        let state = SMBNotifyWatcherState(
            context: context,
            directory: Bridge.FileHandle(raw: OpaquePointer(bitPattern: 1)!),
            options: [],
            filter: .all,
            continuation: continuation,
            onFinish: { _ in }
        )

        #expect(throws: SMBError.operationRequestedAfterConnectionClosed) {
            try connection.registerAndStartNotifyWatcher(state)
        }
        #expect(connection.protectedNotifyWatchers.current.isEmpty)
    }

    @Test("a fatal bridge service error marks the public connection disconnected")
    func fatalServiceFailureClosesPublicConnection() async throws {
        let context = try Bridge.createContext()
        let connection = SMBClient(
            server: SMBLocation(host: "server"),
            share: "share",
            configuration: SMBConfiguration(),
            credentials: nil,
            context: context,
            maxReadSize: 1024,
            maxWriteSize: 1024
        )
        defer { await Bridge.destroyContext(context: context) }

        await #expect(throws: SMBError.self) {
            try await Bridge.fileAttributes(context: context, path: "missing")
        }
        #expect(connection.closed)
        #expect(throws: SMBError.operationRequestedAfterConnectionClosed) {
            try connection.requireContext()
        }
    }

    @Test("a fatal notification service error destroys its shared context")
    func fatalNotificationServiceFailureDestroysContext() async throws {
        let context = try Bridge.createContext()
        defer { await Bridge.destroyContext(context: context) }

        await #expect(throws: SMBError.self) {
            try await Bridge.serviceEvents(context: context)
        }
        #expect(!context.isAlive)
        await #expect(throws: SMBError.operationRequestedAfterConnectionClosed) {
            try await Bridge.user(context: context)
        }
    }
}
