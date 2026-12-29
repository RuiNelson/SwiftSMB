@testable import SwiftSMB
import Foundation
import SMB2
import Testing
#if canImport(Android)
    import Android
#endif

// MARK: - Context configuration (no server required)

struct ContextConfigurationTests {
    @Test("set and get user") func setAndGetUser() async throws {
        try await withFreshContext { ctx in
            try await Bridge.setUser(context: ctx, user: "alice")
            #expect(try await Bridge.user(context: ctx) == "alice")
        }
    }

    @Test("set and get domain") func setAndGetDomain() async throws {
        try await withFreshContext { ctx in
            try await Bridge.setDomain(context: ctx, domain: "CORP")
            #expect(try await Bridge.domain(context: ctx) == "CORP")
        }
    }

    @Test("set and get workstation") func setAndGetWorkstation() async throws {
        try await withFreshContext { ctx in
            try await Bridge.setWorkstation(context: ctx, workstation: "MYPC")
            #expect(try await Bridge.workstation(context: ctx) == "MYPC")
        }
    }

    @Test("server GUID converts SMB wire byte order to UUID")
    func serverGUIDConvertsSMBWireByteOrderToUUID() async throws {
        try await withFreshContext { ctx in
            let wireBytes: [UInt8] = [
                0x33,
                0x22,
                0x11,
                0x00,
                0x55,
                0x44,
                0x77,
                0x66,
                0x88,
                0x99,
                0xAA,
                0xBB,
                0xCC,
                0xDD,
                0xEE,
                0xFF,
            ]
            withUnsafeMutableBytes(of: &ctx.raw.pointee.server_guid) { buffer in
                buffer.copyBytes(from: wireBytes)
            }

            let guid = try await Bridge.serverGUID(context: ctx)
            #expect(guid.uuidString == "00112233-4455-6677-8899-AABBCCDDEEFF")
        }
    }

    @Test("typed encryption policy configures libsmb2 tri-state")
    func typedEncryptionPolicyConfiguresLibSMB2TriState() async throws {
        try await withFreshContext { ctx in
            try await SMBClient.configure(ctx, with: SMBConfiguration(encryption: .automatic))
            #expect(ctx.raw.pointee.seal_requested == 0)

            try await SMBClient.configure(ctx, with: SMBConfiguration(encryption: .disabled))
            #expect(ctx.raw.pointee.seal_requested == -1)

            try await SMBClient.configure(ctx, with: SMBConfiguration(encryption: .required))
            #expect(ctx.raw.pointee.seal_requested == 1)
        }
    }

    @Test("dialect preference configures libsmb2 version, minimum dialect, and requirement")
    func dialectPreferenceConfiguresLibSMB2Version() async throws {
        let expectations: [(
            SMBConfiguration.DialectPreference,
            smb2_negotiate_version,
            UInt16,
            Bridge.DialectRequirement?
        )] = [
            (.any, SMB2_VERSION_ANY, 0, nil),
            (.atLeast(.smb2_02), SMB2_VERSION_ANY, 0x0202, .atLeast(.smb2_02)),
            (.atLeast(.smb2_10), SMB2_VERSION_ANY, 0x0210, .atLeast(.smb2_10)),
            (.atLeast(.smb3_00), SMB2_VERSION_ANY3, 0x0300, .atLeast(.smb3_00)),
            (.atLeast(.smb3_02), SMB2_VERSION_ANY3, 0x0302, .atLeast(.smb3_02)),
            (.atLeast(.smb3_11), SMB2_VERSION_0311, 0x0311, .atLeast(.smb3_11)),
            (.exact(.smb2_02), SMB2_VERSION_0202, 0, .exact(.smb2_02)),
            (.exact(.smb2_10), SMB2_VERSION_0210, 0, .exact(.smb2_10)),
            (.exact(.smb3_00), SMB2_VERSION_0300, 0, .exact(.smb3_00)),
            (.exact(.smb3_02), SMB2_VERSION_0302, 0, .exact(.smb3_02)),
            (.exact(.smb3_11), SMB2_VERSION_0311, 0, .exact(.smb3_11)),
        ]

        for (preference, expectedVersion, expectedMinVersion, expectedRequirement) in expectations {
            try await withFreshContext { ctx in
                try await SMBClient.configure(ctx, with: SMBConfiguration(dialect: preference))
                #expect(ctx.raw.pointee.version == expectedVersion)
                #expect(ctx.raw.pointee.min_version == expectedMinVersion)
                #expect(preference.bridgeRequirement == expectedRequirement)
            }
        }

        // Switching from a minimum back to an exact version clears min_version.
        try await withFreshContext { ctx in
            try await Bridge.setDialect(context: ctx, dialect: .atLeast(.smb3_02))
            #expect(ctx.raw.pointee.min_version == 0x0302)
            try await Bridge.setDialect(context: ctx, dialect: .smb2_02)
            #expect(ctx.raw.pointee.version == SMB2_VERSION_0202)
            #expect(ctx.raw.pointee.min_version == 0)
        }
    }

    @Test("a server without an acceptable dialect always fails with EPROTONOSUPPORT")
    func unsupportedDialectErrorIsUniform() {
        func error(
            _ requirement: Bridge.DialectRequirement?,
            negotiated: Bridge.DialectRevision = Bridge.DialectRevision(rawValue: 0),
            status: SMBStatus? = nil
        ) -> SMBError? {
            Bridge.unsupportedDialectError(
                requirement: requirement,
                negotiated: negotiated,
                connectError: status.map {
                    .ntStatus($0, posixCode: nil, operation: "smb2_connect_share", message: "")
                }
            )
        }

        let unsupported = [
            // Refused every dialect offered.
            error(.atLeast(.smb3_11), status: .notSupported),
            error(.exact(.smb3_11), status: .notSupported),
            // Picked an unacceptable dialect, and connected or failed later.
            error(.atLeast(.smb3_02), negotiated: .smb3_00),
            error(.atLeast(.smb3_02), negotiated: .smb3_00, status: .logonFailure),
            error(.exact(.smb3_00), negotiated: .smb3_11),
        ]
        for error in unsupported {
            #expect(error?.posixCode == EPROTONOSUPPORT)
            #expect(error?.operation == "smb2_connect_share")
        }

        let unrelated = [
            error(nil, status: .notSupported),
            error(.atLeast(.smb3_02), status: .accessDenied),
            error(.exact(.smb3_02), status: .accessDenied),
            error(.atLeast(.smb3_02), negotiated: .smb3_02),
            error(.exact(.smb3_02), negotiated: .smb3_02),
            error(.atLeast(.smb3_02), negotiated: .smb3_11, status: .notSupported),
            error(.exact(.smb3_11), negotiated: .smb3_11, status: .notSupported),
        ]
        #expect(unrelated.allSatisfy { $0 == nil })
    }

    @Test("operations on a destroyed context throw instead of touching it")
    func operationsOnDestroyedContextThrow() async throws {
        let ctx = try Bridge.createContext()
        await Bridge.destroyContext(context: ctx)

        await SMBMisuseScope.$assertsOnMisuse.withValue(false) {
            await #expect(throws: SMBMisuseError.clientUsedAfterClosing) {
                try await Bridge.user(context: ctx)
            }
        }
        // Destroying twice is a no-op.
        await Bridge.destroyContext(context: ctx)
    }

    @Test("commands on a context without a connection fail instead of hanging")
    func commandsOnContextWithoutConnectionFail() async throws {
        try await withFreshContext { ctx in
            // `getFileAttributes` services the context itself; without a connection poll() ignores the descriptor.
            // Destroying the context afterwards runs the queued callbacks, which must not touch freed state.
            await #expect(throws: SMBError.posix(
                code: ENOTCONN,
                operation: "smb2_service",
                message: "No connection exists"
            )) {
                try await Bridge.fileAttributes(context: ctx, path: "missing")
            }
        }
    }

    @Test("separate contexts can be created and destroyed concurrently")
    func separateContextsCanBeCreatedAndDestroyedConcurrently() async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0 ..< 32 {
                group.addTask {
                    try await withFreshContext { ctx in
                        try await Bridge.setUser(context: ctx, user: "user\(index)")
                        #expect(try await Bridge.user(context: ctx) == "user\(index)")
                    }
                }
            }
            try await group.waitForAll()
        }
    }
}

// MARK: - URL parsing (no server connection)

struct URLParsingTests {
    @Test("parses basic URL") func parsesBasicURL() throws {
        let url = try Bridge.parseURL("smb://myserver/myshare")
        #expect(url.server == "myserver")
        #expect(url.share == "myshare")
        #expect(url.user == nil)
        #expect(url.domain == nil)
        #expect(url.path == nil)
    }

    @Test("parses URL with user") func parsesURLWithUser() throws {
        let url = try Bridge.parseURL("smb://alice@myserver/myshare")
        #expect(url.user == "alice")
        #expect(url.server == "myserver")
        #expect(url.share == "myshare")
    }

    @Test("parses URL with domain") func parsesURLWithDomain() throws {
        let url = try Bridge.parseURL("smb://CORP;alice@myserver/myshare")
        #expect(url.domain == "CORP")
        #expect(url.user == "alice")
        #expect(url.server == "myserver")
    }

    @Test("parses URL with port") func parsesURLWithPort() throws {
        let url = try Bridge.parseURL("smb://myserver:4445/myshare")
        // libsmb2 embeds the port in the server string
        #expect(url.server.hasPrefix("myserver"))
        #expect(url.share == "myshare")
    }

    @Test("parses URL with path") func parsesURLWithPath() throws {
        let url = try Bridge.parseURL("smb://myserver/myshare/some/path")
        #expect(url.server == "myserver")
        #expect(url.share == "myshare")
        #expect(url.path == "some/path")
    }

    @Test("invalid URL throws") func invalidURLThrows() {
        #expect(throws: SMBError.self) {
            try Bridge.parseURL("not-an-smb-url")
        }
    }
}

@discardableResult
private func withFreshContext<T>(_ body: (Bridge.Context) async throws -> T) async throws -> T {
    let ctx = try Bridge.createContext()
    defer { await Bridge.destroyContext(context: ctx) }
    return try await body(ctx)
}
