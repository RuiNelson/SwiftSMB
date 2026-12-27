import Foundation
import SwiftSMB
import Testing

private final class TransferProgressValues: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [UInt64] = []

    func append(_ value: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        values.append(value)
    }

    var snapshot: [UInt64] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

private final class GracefulDisconnectRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Swift.Error>?

    func request(on connection: SMBClient) {
        lock.lock()
        defer { lock.unlock() }
        guard task == nil else { return }
        task = Task { try await connection.closeGracefully() }
    }

    var requestedTask: Task<Void, Swift.Error>? {
        lock.lock()
        defer { lock.unlock() }
        return task
    }
}

@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBConvenienceRegressionTests {
    @Test("graceful disconnect waits for the complete atomic upload and its commit")
    func gracefulDisconnectFinishesAtomicUpload() async throws {
        let connection = try await convenienceRegressionConnection()
        defer { try? await connection.close() }
        let verificationConnection = try await convenienceRegressionConnection()
        defer { try? await verificationConnection.close() }
        let directory = uniquePath("upload-graceful-disconnect")
        try await verificationConnection.createDirectory(path: directory)
        defer { try? await verificationConnection.delete(path: directory) }
        let remote = directory + "/destination.bin"
        try await verificationConnection.dumpToFile(Data([0xAA]), path: remote)
        let local = convenienceRegressionLocalURL()
        defer { try? FileManager.default.removeItem(at: local) }
        let expected = Data((0 ..< 64 * 1024).map { UInt8(truncatingIfNeeded: $0) })
        try expected.write(to: local)
        let disconnection = GracefulDisconnectRequest()

        try await connection
            .upload(from: local, to: remote, overwrite: true, bufferSize: 256) { transferred, total, _, _ in
                if transferred == 256 {
                    #expect(transferred < total)
                    disconnection.request(on: connection)
                }
                if transferred == total {
                    #expect(transferred == UInt64(expected.count))
                    #expect(!connection.closed)
                }
                return true
            }
        let disconnectTask = try #require(disconnection.requestedTask)
        try await withTimeout(seconds: 5) { try await disconnectTask.value }
        #expect(connection.closed)
        await #expect(try verificationConnection.loadFile(path: remote) == expected)
        let entries = try await verificationConnection.listDirectory(path: directory)
        #expect(entries.filter { $0.name != "." && $0.name != ".." }.map(\.name) == ["destination.bin"])
    }

    @Test("explicit transfer blocks override the configured default")
    func explicitBlockSizesOverrideConfiguredDefault() async throws {
        let connection = try await convenienceRegressionConnection()
        defer { try? await connection.close() }
        let remote = uniquePath("transfer-preferred-block")
        defer { try? await connection.deleteFile(path: remote) }
        let local = convenienceRegressionLocalURL()
        let downloaded = convenienceRegressionLocalURL()
        defer {
            try? FileManager.default.removeItem(at: local)
            try? FileManager.default.removeItem(at: downloaded)
        }
        let expected = Data((0 ..< 19).map(UInt8.init))
        try expected.write(to: local)

        let uploadBlocks = TransferProgressValues()
        try await connection.upload(from: local, to: remote, bufferSize: 16) { transferred, _, _, _ in
            uploadBlocks.append(transferred)
            return true
        }
        #expect(uploadBlocks.snapshot == [16, 19])

        let downloadBlocks = TransferProgressValues()
        try await connection.download(from: remote, to: downloaded, bufferSize: 16) { transferred, _, _, _ in
            downloadBlocks.append(transferred)
            return true
        }
        #expect(downloadBlocks.snapshot == [16, 19])
        #expect(try Data(contentsOf: downloaded) == expected)
    }

    #if !os(Windows)
        @Test("uploading a local symbolic link uses its target size")
        func uploadLocalSymbolicLinkUsesTargetSize() async throws {
            let connection = try await convenienceRegressionConnection()
            defer { try? await connection.close() }
            let remote = uniquePath("upload-local-symlink")
            defer { try? await connection.deleteFile(path: remote) }
            let source = convenienceRegressionLocalURL()
            let link = convenienceRegressionLocalURL()
            defer {
                try? FileManager.default.removeItem(at: link)
                try? FileManager.default.removeItem(at: source)
            }
            let expected = Data(repeating: 0x5A, count: 97)
            try expected.write(to: source)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)

            try await connection.upload(from: link, to: remote) { transferred, total, _, _ in
                #expect(total == UInt64(expected.count))
                #expect(transferred <= total)
                return true
            }
            await #expect(try connection.loadFile(path: remote) == expected)
        }
    #endif

    @Test("a shrinking source cannot replace an atomic upload destination")
    func shrinkingLocalSourceDoesNotCommitPartialUpload() async throws {
        let connection = try await convenienceRegressionConnection()
        defer { try? await connection.close() }
        let directory = uniquePath("upload-shrinking-source")
        try await connection.createDirectory(path: directory)
        defer { try? await connection.delete(path: directory) }
        let remote = directory + "/destination.bin"
        let previous = Data([0xAA, 0xBB])
        try await connection.dumpToFile(previous, path: remote)
        let local = convenienceRegressionLocalURL()
        try Data(repeating: 0x42, count: 64).write(to: local)
        defer { try? FileManager.default.removeItem(at: local) }

        // How much was sent before the source shrank depends on how many blocks were read ahead.
        await #expect {
            try await connection
                .upload(from: local, to: remote, overwrite: true, bufferSize: 4) { transferred, _, _, _ in
                    if transferred == 4 {
                        do {
                            let handle = try FileHandle(forWritingTo: local)
                            defer { try? handle.close() }
                            try handle.truncate(atOffset: 0)
                        }
                        catch {
                            Issue.record(error)
                        }
                    }
                    return true
                }
        } throws: { error in
            guard case let SMBFileTransferErrors.shortRead(expected, actual) = error else { return false }
            return expected == 64 && actual >= 4 && actual < 64
        }
        await #expect(try connection.loadFile(path: remote) == previous)
        let entries = try await connection.listDirectory(path: directory)
        #expect(entries.filter { $0.name != "." && $0.name != ".." }.map(\.name) == ["destination.bin"])
    }

    @Test("a growing upload source stops at its advertised transfer length")
    func growingLocalSourceDoesNotExceedAdvertisedLength() async throws {
        let connection = try await convenienceRegressionConnection()
        defer { try? await connection.close() }
        let remote = uniquePath("upload-growing-source")
        defer { try? await connection.deleteFile(path: remote) }
        let local = convenienceRegressionLocalURL()
        defer { try? FileManager.default.removeItem(at: local) }
        let expected = Data([1, 2, 3, 4])
        try expected.write(to: local)

        try await connection.upload(from: local, to: remote, bufferSize: 2) { transferred, total, _, _ in
            #expect(total == 4)
            #expect(transferred <= total)
            if transferred == 2 {
                do {
                    let handle = try FileHandle(forWritingTo: local)
                    defer { try? handle.close() }
                    try handle.seekToEnd()
                    try handle.write(contentsOf: Data(repeating: 0xFF, count: 16))
                }
                catch {
                    Issue.record(error)
                }
            }
            return true
        }
        await #expect(try connection.loadFile(path: remote) == expected)
    }

    @Test("an invalid local upload source does not create remote ancestors")
    func invalidLocalSourceDoesNotCreateRemoteParents() async throws {
        let connection = try await convenienceRegressionConnection()
        defer { try? await connection.close() }
        let directory = uniquePath("upload-invalid-source")
        defer { try? await connection.delete(path: directory) }

        await #expect(throws: SMBFileTransferErrors.localFileNotFound) {
            try await connection.upload(
                from: convenienceRegressionLocalURL(),
                to: directory + "/one/file.bin"
            ) { _, _, _, _ in true }
        }
        await #expect(try connection.stat(path: directory) == nil)
    }

    @Test("an already cancelled recursive removal preserves a file and empty directory")
    func cancelledRemoveItemPreservesEntries() async throws {
        let connection = try await convenienceRegressionConnection()
        defer { try? await connection.close() }
        let directory = uniquePath("remove-cancelled-directory")
        let file = uniquePath("remove-cancelled-file")
        try await connection.createDirectory(path: directory)
        try await connection.dumpToFile(Data([1]), path: file)
        defer {
            try? await connection.deleteDirectory(path: directory)
            try? await connection.deleteFile(path: file)
        }

        for path in [directory, file] {
            let task = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                try await connection.delete(path: path)
            }
            await #expect(throws: CancellationError.self) { try await task.value }
        }
        await #expect(try connection.statDirectory(path: directory) != nil)
        await #expect(try connection.statFile(path: file) != nil)
    }

    @Test("an already cancelled directory read leaves the stream untouched")
    func cancelledReadAllDoesNotConsumeStream() async throws {
        let connection = try await convenienceRegressionConnection()
        defer { try? await connection.close() }
        let directory = try await connection.openDirectory(path: TestContent.testdirPath)
        defer { await directory.close() }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await directory.readAll()
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try await directory.readNext() != nil)
    }

    @Test("competing copies preserve the destination created by the successful copy")
    func competingCopiesPreserveSuccessfulDestination() async throws {
        let connection = try await convenienceRegressionConnection()
        defer { try? await connection.close() }
        let destination = uniquePath("copy-competing-destination")
        defer { try? await connection.deleteFile(path: destination) }

        func copy() async -> Bool {
            do {
                try await connection.copyFile(from: TestContent.helloPath, to: destination)
                return true
            }
            catch {
                return false
            }
        }
        async let first = copy()
        async let second = copy()
        let results = await [first, second]
        #expect(results.filter(\.self).count == 1)
        await #expect(try connection.loadFile(path: destination) == Data(TestContent.helloBytes))
    }

    @Test("directories with names only NTFS reserves open by the name the server returns (issue #12)")
    func ntfsReservedDirectoryNamesOpen() async throws {
        let connection = try await convenienceRegressionConnection()
        defer { try? await connection.close() }
        let parent = uniquePath("ntfs-reserved-names")
        try await connection.createDirectory(path: parent)
        defer { try? await connection.delete(path: parent) }

        let names = ["Music", "CON", "COM1"]
        for name in names {
            try await connection.createDirectory(path: parent + "/" + name)
            try await connection.dumpToFile(Data(name.utf8), path: parent + "/" + name + "/sample.mp3")
        }

        // Samba mangles names Windows reserves into 8.3 names in listings (macOS returns them unchanged), so every
        // child is opened by the name the listing returns, and then by the name it was created with.
        let listed = try await connection.listDirectory(path: parent).map(\.name).filter { $0 != "." && $0 != ".." }
        #expect(listed.count == names.count, "\(listed)")
        var contents: Set<String> = []
        for name in listed {
            let path = parent + "/" + name
            #expect(try await connection.listDirectory(path: path).map(\.name).contains("sample.mp3"))
            try await contents.insert(String(decoding: connection.loadFile(path: path + "/sample.mp3"), as: UTF8.self))
        }
        #expect(contents == Set(names))
        for name in names {
            #expect(try await connection.loadFile(path: parent + "/" + name + "/sample.mp3") == Data(name.utf8))
        }
    }

    /// Names NTFS rejects that a Samba share on a Unix file system stores as they are.
    static let ntfsOnlyNames = ["file.", "name ", "CON", "com1.txt", "Lpt9.log"]

    @Test("the Unix rules let a Samba share store names NTFS rejects", arguments: [
        SMBConfiguration.PathValidation.smb,
        .unixOverSMB,
    ])
    func unixRulesStoreNamesNTFSRejects(_ validation: SMBConfiguration.PathValidation) async throws {
        let connection = try await pathValidationConnection(validation)
        defer { try? await connection.close() }
        let parent = uniquePath("path-validation-\(validation.rawValue)")
        try await connection.createDirectory(path: parent)
        defer { try? await connection.delete(path: parent) }

        for name in Self.ntfsOnlyNames {
            try await connection.dumpToFile(Data(name.utf8), path: parent + "/" + name)
        }
        for name in Self.ntfsOnlyNames {
            #expect(try await connection.loadFile(path: parent + "/" + name) == Data(name.utf8), "\(name)")
        }
        let listed = try await connection.listDirectory(path: parent).filter { $0.name != "." && $0.name != ".." }
        #expect(listed.count == Self.ntfsOnlyNames.count)
    }

    @Test("the NTFS rules reject those names before any request reaches the server")
    func ntfsRulesRejectNamesLocally() async throws {
        let connection = try await pathValidationConnection(.ntfsOverSMB)
        defer { try? await connection.close() }
        let parent = uniquePath("path-validation-ntfs")
        try await connection.createDirectory(path: parent)
        defer { try? await connection.delete(path: parent) }

        for name in Self.ntfsOnlyNames {
            await #expect(throws: SMBError.invalidArgument(
                .invalidPathComponent(name),
                operation: "SMBClient.dumpToFile"
            )) {
                try await connection.dumpToFile(Data(name.utf8), path: parent + "/" + name)
            }
            await #expect(throws: SMBError.invalidArgument(
                .invalidPathComponent(name),
                operation: "SMBClient.createDirectory"
            )) {
                try await connection.createDirectory(path: parent + "/" + name)
            }
        }
        let listed = try await connection.listDirectory(path: parent)
        #expect(listed.isEmpty)
    }

    @Test("the Unix rules reject a name over 255 UTF-8 bytes that the SMB rules leave to the server")
    func unixRulesRejectOverlongUTF8Names() async throws {
        let name = String(repeating: "音", count: 86)
        #expect(name.utf16.count == 86)
        #expect(name.utf8.count == 258)

        let unix = try await pathValidationConnection(.unixOverSMB)
        defer { try? await unix.close() }
        let smb = try await pathValidationConnection(.smb)
        defer { try? await smb.close() }
        let parent = uniquePath("path-validation-utf8")
        try await smb.createDirectory(path: parent)
        defer { try? await smb.delete(path: parent) }

        await #expect(throws: SMBError.invalidArgument(
            .invalidPathComponent(name),
            operation: "SMBClient.dumpToFile"
        )) {
            try await unix.dumpToFile(Data(), path: parent + "/" + name)
        }

        // The SMB rules accept the name, so the request reaches Samba, whose file system refuses it.
        let serverError = await #expect(throws: SMBError.self) {
            try await smb.dumpToFile(Data(), path: parent + "/" + name)
        }
        if case .invalidArgument = serverError {
            Issue.record("Expected the server to reject the name, got \(String(describing: serverError))")
        }

        // A name that fits in 255 UTF-8 bytes is stored under the Unix rules.
        let fitting = String(repeating: "音", count: 85)
        try await unix.dumpToFile(Data(fitting.utf8), path: parent + "/" + fitting)
        #expect(try await unix.loadFile(path: parent + "/" + fitting) == Data(fitting.utf8))
    }
}

private func pathValidationConnection(_ validation: SMBConfiguration.PathValidation) async throws -> SMBClient {
    try await SMBClient(
        SMBLocation(host: testServerHost),
        share: TestShare.public,
        configuration: SMBConfiguration(pathValidation: validation)
    )
}

private func convenienceRegressionConnection() async throws -> SMBClient {
    try await SMBClient(
        SMBLocation(host: testServerHost),
        share: TestShare.public,
        configuration: SMBConfiguration(blockSize: 4)
    )
}

private func convenienceRegressionLocalURL() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
}
