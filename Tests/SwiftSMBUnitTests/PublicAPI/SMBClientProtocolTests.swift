import Foundation
import SwiftSMB
import Testing

/// The public protocols can be implemented outside SwiftSMB, and their shorter forms reach the requirements. This file
/// imports the module without `@testable`, as a test double in an app does.
struct SMBClientProtocolTests {
    @Test("a client of any type opens, writes and reads files through the protocols")
    func fileThroughProtocols() async throws {
        let client: any SMBClientProtocol = try await InMemoryClient("memory", share: "Share")

        let file: any SMBFileProtocol = try await client.openFile([.read, .write, .create], path: "a.txt")
        try await file.write(Data("hello".utf8))
        try await file.seek(offset: 1, from: .start)
        #expect(try await file.read(upTo: 2) == Data("el".utf8))
        #expect(try await file.readAll() == Data("lo".utf8))
        #expect(try await file.read(upTo: 2) == nil)
        #expect(try await file.readAll() == nil)
        #expect(try await file.pread(upTo: 10, at: 3) == Data("lo".utf8))
        #expect(try await file.pread(upTo: 10, at: 100) == nil)
        try await file.pwrite(Data("J".utf8), at: 0)
        #expect(try await file.stat.size == 5)
        #expect(try await file.allocatedRanges() == [0 ..< 5])
        try await file.lock(.exclusive, nonBlocking: true)
        try await file.unlock()
        try await file.close()
        #expect(file.closed)

        #expect(try await client.loadFile(path: "a.txt") == Data("Jello".utf8))
    }

    @Test("the shorter forms of openFile pass the documented defaults")
    func openFileShorterForms() async throws {
        let client = try await InMemoryClient("memory", share: "Share")
        func open(_ client: some SMBClientProtocol) async throws {
            _ = try await client.openFile(.read, path: "a.txt")
            _ = try await client.openFile(.read, path: "a.txt", opLock: .batch)
            let file = try await client.openFile(.read, path: "a.txt", stream: "note")
            #expect(file.stream == "note")
            _ = try await client.openFile(.read, path: "a.txt", sharing: .read)
        }
        try await open(client)
        #expect(client.opened == [
            OpenedFile(stream: nil, sharing: [.read, .write], opLock: .none),
            OpenedFile(stream: nil, sharing: [.read, .write], opLock: .batch),
            OpenedFile(stream: "note", sharing: [.read, .write], opLock: .none),
            OpenedFile(stream: nil, sharing: .read, opLock: .none),
        ])
    }

    @Test("the shorter forms of a client pass the documented defaults")
    func clientShorterForms() async throws {
        let client: any SMBClientProtocol = try await InMemoryClient("memory", share: "Share")

        try await client.dumpToFile(Data("text".utf8), path: "b.txt")
        try await client.copyFile(from: "b.txt", to: "c.txt")
        #expect(try await client.compareFiles("b.txt", "c.txt"))
        #expect(try await client.listDirectory().map(\.name) == ["b.txt", "c.txt"])
        #expect(try await client.listDirectory(recursive: true).map(\.name) == ["b.txt", "c.txt"])
        #expect(try await client.listDirectory(matching: "*b.txt").map(\.name) == ["b.txt"])
        #expect(try await client.stat(path: "b.txt")?.size == 4)
        #expect(try await client.stat(path: "missing.txt") == nil)
        #expect(try await client.statFile(path: "b.txt")?.size == 4)
        #expect(try await client.statDirectory(path: "b.txt") == nil)
        #expect(try await client.filesystemStat().freeBytes == 4096 * 10)
        #expect(try await client.filesystemStat().totalBytes == 4096 * 100)
        #expect(try await client.filesystemStat().volumeName == "Double")
        #expect(try await client.filesystemStat().flags == [.hardLinks])
        #expect(client.negotiatedDialect == .smb3_11)
        #expect(client.acceptedReadBlockSize == 65536)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try await client.download(from: "b.txt", to: url)
        try await client.upload(from: url, to: "d.txt")
        #expect(try await client.loadFile(path: "d.txt") == Data("text".utf8))

        try await client.closeGracefully()
        #expect(client.closed)
    }

    @Test("shares are listed through the client's type")
    func listShares() async throws {
        let type: any SMBClientProtocol.Type = InMemoryClient.self
        #expect(try await type.listShares("memory").map(\.name) == ["Share"])
    }

    @Test("metadata made from dates gives them back")
    func statFromDates() {
        let modified = Date(timeIntervalSince1970: 1_700_000_000.25)
        let beforeEpoch = Date(timeIntervalSince1970: -1.5)
        let stat = SMBStat(type: .file, size: 7, modificationTime: modified, creationTime: beforeEpoch)

        #expect(stat.modificationTime.date == modified)
        #expect(stat.modificationTime.seconds == 1_700_000_000)
        #expect(stat.modificationTime.nanoseconds == 250_000_000)
        #expect(stat.changeTime.date == modified)
        #expect(stat.creationTime.date == beforeEpoch)
        #expect(stat.creationTime.seconds == -2)
        #expect(stat.creationTime.nanoseconds == 500_000_000)
    }
}

private struct Unsupported: Error {
}

private final class Storage: @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: Data] = [:]

    subscript(path: String) -> Data? {
        get { lock.withLock { files[path] } }
        set { lock.withLock { files[path] = newValue } }
    }

    var paths: [String] { lock.withLock { files.keys.sorted() } }
}

/// How a file was opened, besides its path and flags.
private struct OpenedFile: Equatable {
    let stream: String?
    let sharing: SMBFile.Sharing
    let opLock: SMBFile.OpLock
}

/// What a media loader asks of a client and its file.
enum InMemoryOperation {
    case openFile
    case stat
    case pread
}

final class InMemoryFile: SMBFileProtocol, @unchecked Sendable {
    let id = UUID()
    let path: String
    let stream: String?
    private let storage: Storage
    private var offset = 0
    private(set) var closed = false
    private let willPerform: @Sendable (InMemoryOperation) async throws -> Void

    fileprivate init(
        path: String,
        stream: String?,
        storage: Storage,
        willPerform: @escaping @Sendable (InMemoryOperation) async throws -> Void
    ) {
        self.path = path
        self.stream = stream
        self.storage = storage
        self.willPerform = willPerform
    }

    private var contents: Data { storage[path] ?? Data() }

    func seek(offset: FileOffset, from _: SMBFile.SeekOrigin) async throws -> FileOffset {
        self.offset = Int(offset)
        return offset
    }

    func read(upTo: FileSize, blockSize _: FileSize?) async throws -> Data? {
        precondition(upTo > 0)
        let data = Data(contents.dropFirst(offset).prefix(Int(clamping: upTo)))
        offset += data.count
        return data.isEmpty ? nil : data
    }

    func readAll(blockSize: FileSize?) async throws -> Data? {
        try await read(upTo: .max, blockSize: blockSize)
    }

    func pread(upTo: FileSize, at offset: FileOffset, blockSize _: FileSize?) async throws -> Data? {
        precondition(upTo > 0)
        try await willPerform(.pread)
        let data = Data(contents.dropFirst(Int(offset)).prefix(Int(clamping: upTo)))
        return data.isEmpty ? nil : data
    }

    func write(_ data: Data, blockSize: FileSize?) async throws -> FileSize {
        let count = try await pwrite(data, at: FileOffset(offset), blockSize: blockSize)
        offset += Int(count)
        return count
    }

    func pwrite(_ data: Data, at offset: FileOffset, blockSize _: FileSize?) async throws -> FileSize {
        let old = contents
        storage[path] = Data(old.prefix(Int(offset))) + data + Data(old.dropFirst(Int(offset) + data.count))
        return FileSize(data.count)
    }

    func fsync() async throws {
    }

    func close() async throws { closed = true }
    var stat: SMBStat {
        get async throws {
            try await willPerform(.stat)
            return SMBStat(
                type: .file,
                size: FileSize(contents.count),
                modificationTime: Date(timeIntervalSince1970: 0)
            )
        }
    }

    func truncate(toSize newSize: FileSize) async throws { storage[path] = Data(contents.prefix(Int(newSize))) }
    func setSparse(_: Bool) async throws {
    }

    func zero(_: Range<FileOffset>) async throws {
    }

    func allocatedRanges(in range: Range<FileOffset>?) async throws -> [Range<FileOffset>] {
        [range ?? 0 ..< FileOffset(contents.count)]
    }

    func lock(_: SMBFile.LockMode, nonBlocking _: Bool, range _: Range<FileOffset>?) async throws {
    }

    func unlock(range _: Range<FileOffset>?) async throws {
    }
}

final class InMemoryClient: SMBClientProtocol, @unchecked Sendable {
    let id = UUID()
    let server: SMBLocation
    let share: String
    let configuration: SMBConfiguration
    let negotiatedDialect: SMBConfiguration.Dialect = .smb3_11
    let serverGUID = UUID()
    let sessionID: UInt64 = 1
    let maxReadSize: FileSize = 65536
    let maxWriteSize: FileSize = 65536
    let acceptedReadBlockSize: FileSize = 65536
    let acceptedWriteBlockSize: FileSize = 65536
    private let storage = Storage()
    private(set) var closed = false
    fileprivate private(set) var opened: [OpenedFile] = []
    /// Runs as an operation arrives, before it does anything. What it throws, the operation throws.
    var willPerform: @Sendable (InMemoryOperation) async throws -> Void = { _ in }
    var timeout: TimeInterval = .infinity

    init(
        _ server: SMBLocation,
        share: String,
        credentials _: SMBCredentials?,
        configuration: SMBConfiguration
    ) async throws {
        self.server = server
        self.share = share
        self.configuration = configuration
    }

    static func listShares(
        _: SMBLocation,
        credentials _: SMBCredentials?,
        configuration _: SMBConfiguration,
        includeHidden _: Bool,
        detail _: SMBShare.Detail
    ) async throws -> [SMBShare] {
        [SMBShare(name: "Share", kind: .diskTree)]
    }

    func close() async throws { closed = true }
    func closeGracefully() async throws { closed = true }
    func fork() async throws -> InMemoryClient { self }

    var latency: TimeInterval { 0 }

    var isKeepAliveRunning: Bool { false }
    func startKeepAlive(_: SMBKeepAlive.Configuration) throws {
    }

    func stopKeepAlive() {
    }

    func listDirectory(path: String, matching pattern: String) async throws -> [SMBDirectory.Entry] {
        // Enough of a pattern for these tests: `*` and an extension.
        try await listDirectory(path: path, recursive: false).filter { $0.name.hasSuffix(pattern.dropFirst()) }
    }

    func listDirectory(path _: String, recursive _: Bool, followLinks _: Bool) async throws -> [SMBDirectory.Entry] {
        storage.paths.map { path in
            let size = FileSize(storage[path]?.count ?? 0)
            return SMBDirectory.Entry(name: path, stat: SMBStat(type: .file, size: size, modificationTime: Date()))
        }
    }

    func stat(path: String) async throws -> SMBStat? {
        guard let data = storage[path] else { return nil }
        return SMBStat(type: .file, size: FileSize(data.count), modificationTime: Date())
    }

    func statFile(path: String) async throws -> SMBStat? {
        try await stat(path: path)
    }

    func statDirectory(path _: String) async throws -> SMBStat? {
        nil
    }

    func attributes(path _: String) async throws -> SMBStat.Attributes { [] }
    func streams(path _: String) async throws -> [SMBFile.NamedStream] { [SMBFile.NamedStream(name: "note", size: 4)] }
    let snapshot: SMBSnapshot? = nil
    func snapshots() async throws -> [SMBSnapshot] { [] }
    func fork(at _: SMBSnapshot) async throws -> Self { throw Unsupported() }
    func canonicalPath(path: String) async throws -> String { path }
    func securityDescriptor(path _: String) async throws -> SMBSecurityDescriptor { SMBSecurityDescriptor() }
    func accessRights(path _: String) async throws -> SMBSecurityDescriptor.AccessMask { [.readData, .writeData] }
    func filesystemStat(path _: String) async throws -> SMBFilesystemStat {
        SMBFilesystemStat(blockSize: 4096, blocks: 100, freeBlocks: 10, flags: [.hardLinks], volumeName: "Double")
    }

    func compareFiles(
        _ pathA: String,
        _ pathB: String,
        scan _: SMBClient.FileCompareScan,
        maximumBlockSize _: FileSize,
        minimumCoverage _: Double
    ) async throws -> Bool {
        storage[pathA] == storage[pathB]
    }

    func compareFiles(
        local _: URL,
        remote _: String,
        scan _: SMBClient.FileCompareScan,
        maximumBlockSize _: FileSize,
        minimumCoverage _: Double
    ) async throws -> Bool {
        throw Unsupported()
    }

    func createDirectory(path _: String, makePath _: Bool) async throws {
    }

    func rename(from _: String, to _: String, overwrite _: Bool) async throws { throw Unsupported() }
    func deleteFile(path: String) async throws { storage[path] = nil }
    func deleteDirectory(path _: String) async throws {
    }

    func delete(path: String) async throws { storage[path] = nil }
    func truncateFile(path _: String, toSize _: FileSize) async throws { throw Unsupported() }
    func changeDate(
        path _: String,
        creation _: Date?,
        modification _: Date?,
        change _: Date?,
        access _: Date?
    ) async throws {
    }

    func changeAttributes(path _: String, _: (SMBStat.Attributes) -> SMBStat.Attributes) async throws {
    }

    func setSecurityDescriptor(_: SMBSecurityDescriptor, path _: String) async throws {
    }

    func copyFile(
        from sourcePath: String,
        to destinationPath: String,
        overwrite: Bool,
        continuation _: @escaping SMBClient.TransferProgress
    ) async throws {
        guard overwrite || storage[destinationPath] == nil else {
            throw SMBFileTransferErrors.remoteFileAlreadyExists(path: destinationPath)
        }
        storage[destinationPath] = storage[sourcePath]
    }

    func followLink(path _: String, bufferSize _: FileSize) async throws -> String { throw Unsupported() }
    func createSymLink(path _: String, destination _: String, isDirectory _: Bool?, isAbsolute _: Bool) async throws {
    }

    func createHardLink(path _: String, existingPath _: String) async throws {
    }

    func openFile(
        _ flags: SMBFile.OpenFlags,
        path: String,
        stream: String?,
        sharing: SMBFile.Sharing,
        opLock: SMBFile.OpLock
    ) async throws -> InMemoryFile {
        try await willPerform(.openFile)
        opened.append(OpenedFile(stream: stream, sharing: sharing, opLock: opLock))
        if flags.contains(.truncate) {
            storage[path] = nil
        }
        return InMemoryFile(path: path, stream: stream, storage: storage, willPerform: willPerform)
    }

    func loadFile(path: String, blockSize _: FileSize?) async throws -> Data {
        guard let data = storage[path] else {
            throw SMBFileTransferErrors.remoteFileNotFound(path: path)
        }
        return data
    }

    func dumpToFile(_ data: Data, path: String, flags: SMBFile.OpenFlags, blockSize _: FileSize?) async throws {
        #expect(flags == [.write, .create, .truncate])
        storage[path] = data
    }

    func upload(
        from localURL: URL,
        to remotePath: String,
        resume _: Bool,
        overwrite _: Bool,
        atomic: Bool,
        makePath: Bool,
        bufferSize _: FileSize?,
        continuation _: @escaping SMBClient.TransferProgress
    ) async throws {
        #expect(atomic && makePath)
        storage[remotePath] = try Data(contentsOf: localURL)
    }

    func download(
        from remotePath: String,
        to localURL: URL,
        resume _: Bool,
        overwrite _: Bool,
        atomic: Bool,
        bufferSize _: FileSize?,
        continuation _: @escaping SMBClient.TransferProgress
    ) async throws {
        #expect(atomic)
        try (storage[remotePath] ?? Data()).write(to: localURL)
    }

    nonisolated(nonsending) func upload(
        from _: InputStream,
        to _: String,
        length _: FileSize?,
        startFromFileOffset _: FileOffset,
        overwrite _: Bool,
        atomic _: Bool,
        makePath _: Bool,
        bufferSize _: FileSize?,
        continuation _: @escaping SMBClient.TransferProgress
    ) async throws {
        throw Unsupported()
    }

    nonisolated(nonsending) func download(
        from _: String,
        to _: OutputStream,
        startFromFileOffset _: FileOffset,
        bufferSize _: FileSize?,
        continuation _: @escaping SMBClient.TransferProgress
    ) async throws {
        throw Unsupported()
    }
}
