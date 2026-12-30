@testable import SwiftSMB
import Foundation
import SMB2
import SMB2.Raw
import Testing

// MARK: - Server configuration

let testServerHost = "localhost:44445"

enum TestShare {
    static let `public` = "public"
    static let `private` = "private"
    static let readonly = "readonly"
    static let hidden = "hidden$"
    /// Keeps Windows access-control lists, named streams, and previous versions.
    static let windows = "windows"
    /// Leaves symbolic links to the client, as a Windows server does.
    static let links = "links"
}

/// A directory of the `windows` share that takes several requests to list.
enum ManyEntries {
    static let path = "Many"
    static let count = 12000

    /// The name of an entry, from 1 to ``count``.
    static func name(_ index: Int) -> String {
        "entry-\(String(repeating: "0", count: 5 - String(index).count))\(index) with a name that takes some room.txt"
    }
}

enum TestCredentials {
    static let user = "smbuser"
    static let password = "smbpass123"
    static let adminUser = "smbadmin"
    static let adminPassword = "smbadmin123"
}

// MARK: - Known test content (baked into the Dockerfile)

enum TestContent {
    static let helloPath = "testdir/hello.txt"
    static let helloBytes = Array("Hello, SMB!\n".utf8)

    static let nestedPath = "testdir/subdir/nested.dat"
    static let nestedBytes = Array("nested content\n".utf8)

    static let subdirPath = "testdir/subdir"
    static let testdirPath = "testdir"
    static let emptyDirPath = "empty_dir"

    static let linkToFilePath = "testdir/link_to_file"
    static let linkToDirPath = "testdir/link_to_dir"
}

// MARK: - Tag

extension Tag {
    @Tag static var integration: Self
}

// MARK: - Context helpers

@discardableResult
func withFreshContext<T>(_ body: (Bridge.Context) async throws -> T) async throws -> T {
    let ctx = try Bridge.createContext()
    defer { await Bridge.destroyContext(context: ctx) }
    return try await body(ctx)
}

private func withShare<T>(
    _ shareName: String,
    credentials: (user: String, password: String)? = nil,
    body: (Bridge.Context) async throws -> T
) async throws -> T {
    let ctx = try Bridge.createContext()
    if let credentials {
        try await Bridge.setUser(context: ctx, user: credentials.user)
        try await Bridge.setPassword(context: ctx, password: credentials.password)
    }
    try await Bridge.connectShare(context: ctx, server: testServerHost, share: shareName)
    defer {
        // The test may have shut the context down itself.
        await SMBMisuseScope.$assertsOnMisuse.withValue(false) {
            try? await Bridge.disconnectShare(context: ctx)
        }
        await Bridge.destroyContext(context: ctx)
    }
    return try await body(ctx)
}

@discardableResult
func withPublicShare<T>(_ body: (Bridge.Context) async throws -> T) async throws -> T {
    try await withShare(TestShare.public, body: body)
}

@discardableResult
func withPrivateShare<T>(_ body: (Bridge.Context) async throws -> T) async throws -> T {
    try await withShare(TestShare.private, credentials: (TestCredentials.user, TestCredentials.password), body: body)
}

@discardableResult
func withReadonlyShare<T>(_ body: (Bridge.Context) async throws -> T) async throws -> T {
    try await withShare(TestShare.readonly, body: body)
}

/// Connects to the share that keeps what a Windows server does, or to `share`.
func windowsShareConnection(share: String = TestShare.windows) async throws -> SMBClient {
    try await SMBClient(
        SMBLocation(host: testServerHost),
        share: share,
        credentials: SMBCredentials(user: TestCredentials.user, password: TestCredentials.password)
    )
}

// MARK: - Directory helpers

func allEntries(context: Bridge.Context, directory: Bridge.DirectoryHandle) async throws -> [Bridge.DirectoryEntry] {
    var entries: [Bridge.DirectoryEntry] = []
    while let entry = try await Bridge.readDir(context: context, directory: directory) {
        entries.append(entry)
    }
    return entries
}

func listDirectory(context: Bridge.Context, path: String) async throws -> [Bridge.DirectoryEntry] {
    let dir = try await Bridge.openDir(context: context, path: path)
    defer { await Bridge.closeDir(context: context, directory: dir) }
    return try await allEntries(context: context, directory: dir)
}

// MARK: - I/O helpers

func readAllBytes(context: Bridge.Context, file: Bridge.FileHandle, chunkSize: Int = 65536) async throws -> [UInt8] {
    var result: [UInt8] = []
    while true {
        let data = try await Bridge.read(context: context, file: file, count: chunkSize)
        guard !data.isEmpty else { break }
        result.append(contentsOf: data)
    }
    return result
}

func readSomeBytes(context: Bridge.Context, file: Bridge.FileHandle, count: Int) async throws -> [UInt8] {
    try await Array(Bridge.read(context: context, file: file, count: count))
}

func readSomeBytesAt(
    context: Bridge.Context,
    file: Bridge.FileHandle,
    count: Int,
    offset: UInt64
) async throws -> [UInt8] {
    try await Array(Bridge.read(context: context, file: file, count: count, offset: offset))
}

func writeAllBytes(context: Bridge.Context, file: Bridge.FileHandle, data: [UInt8]) async throws -> Int {
    try await Bridge.write(context: context, file: file, data: Data(data))
}

func writeAllBytesAt(
    context: Bridge.Context,
    file: Bridge.FileHandle,
    data: [UInt8],
    offset: UInt64
) async throws -> Int {
    try await Bridge.write(context: context, file: file, data: Data(data), offset: offset)
}

func writeAllBytesChunked(context: Bridge.Context, file: Bridge.FileHandle, data: [UInt8]) async throws -> Int {
    let chunkSize = try await min(65536, Int(Bridge.maxWriteSize(context: context)))
    var offset = 0
    while offset < data.count {
        let chunk = Array(data[offset ..< min(offset + chunkSize, data.count)])
        let n = try await writeAllBytesAt(context: context, file: file, data: chunk, offset: UInt64(offset))
        guard n > 0 else {
            throw SMBError.unknown(
                operation: "smb2_write",
                message: "Write made no progress before all test data was written"
            )
        }
        offset += n
    }
    return offset
}

// MARK: - Test isolation

func uniquePath(_ prefix: String = "test") -> String {
    "\(prefix)_\(String(UInt64.random(in: .min ... .max), radix: 16, uppercase: true).prefix(8))"
}

// MARK: - Files held open

private final class HeldOpen: Bridge.PendingOperationState {
    var status: Int32 = 0
    var isFinished = false
}

/// Runs `body` while another connection has `path` open for reading, with every kind of sharing, which SwiftSMB's
/// own files never allow. Closing the connection closes the file.
func withFileHeldOpen(at path: String, _ body: () async throws -> Void) async throws {
    try await withPublicShare { context in
        try await Bridge.perform(context: context) {
            let state = HeldOpen()
            let callbackData = Unmanaged.passRetained(state).toOpaque()
            defer { Bridge.releaseWhenFinished(state, callbackData) }

            var request = smb2_create_request()
            request.impersonation_level = UInt32(SMB2_IMPERSONATION_IMPERSONATION)
            request.desired_access = UInt32(SMB2_FILE_READ_DATA)
            request.share_access = UInt32(SMB2_FILE_SHARE_READ | SMB2_FILE_SHARE_WRITE | SMB2_FILE_SHARE_DELETE)
            request.create_disposition = UInt32(SMB2_FILE_OPEN)
            let pdu = path.withCString { name in
                request.name = name
                return smb2_cmd_create_async(context.raw, &request, { _, status, _, callbackData in
                    guard let callbackData else { return }
                    Unmanaged<HeldOpen>.fromOpaque(callbackData).takeUnretainedValue().finish(status)
                }, callbackData)
            }
            smb2_queue_pdu(context.raw, pdu)
            try Bridge.serviceUntilFinished(context: context, state: state)
            #expect(state.status == 0)
        }
        try await body()
    }
}
