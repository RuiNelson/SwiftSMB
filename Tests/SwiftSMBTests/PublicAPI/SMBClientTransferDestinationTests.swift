import Foundation
import SwiftSMB
import Testing

/// What `upload` and `download` do with a destination that exists, atomic or not: refuse it, overwrite it or resume it.
@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBClientTransferDestinationTests {
    private static let content = Data((0 ..< 32).map { UInt8($0) })
    private static let old = Data("OLD".utf8)

    @Test("upload refuses an existing remote file and leaves it untouched", arguments: [true, false])
    func uploadRefusesExisting(atomic: Bool) async throws {
        try await withFixture { client, remote, local in
            try Self.content.write(to: local)
            try await client.dumpToFile(Self.old, path: remote)

            await #expect(throws: SMBFileTransferErrors.remoteFileAlreadyExists(path: remote)) {
                try await client.upload(from: local, to: remote, atomic: atomic) { _, _, _, _ in true }
            }
            #expect(try await client.loadFile(path: remote) == Self.old)
        }
    }

    @Test("upload never replaces a remote file that appears while it runs")
    func uploadRefusesFileThatAppears() async throws {
        try await withFixture { client, remote, local in
            try Self.content.write(to: local)

            await #expect(throws: SMBFileTransferErrors.remoteFileAlreadyExists(path: remote)) {
                try await client.upload(from: local, to: remote, maxBlockSize: 8) { transferred, _, _, _ in
                    if transferred == 8 {
                        try? await client.dumpToFile(Self.old, path: remote)
                    }
                    return true
                }
            }
            #expect(try await client.loadFile(path: remote) == Self.old)
            #expect(try await names(beside: remote, on: client).count == 1)
        }
    }

    @Test("upload overwrites when asked to", arguments: [true, false])
    func uploadOverwrites(atomic: Bool) async throws {
        try await withFixture { client, remote, local in
            try Self.content.write(to: local)
            try await client.dumpToFile(Data(repeating: 0xEE, count: 64), path: remote)

            try await client.upload(from: local, to: remote, overwrite: true, atomic: atomic) { _, _, _, _ in true }
            #expect(try await client.loadFile(path: remote) == Self.content)
        }
    }

    @Test("upload resumes from the size of the remote file", arguments: [true, false])
    func uploadResumes(atomic: Bool) async throws {
        try await withFixture { client, remote, local in
            try Self.content.write(to: local)

            // Nothing to resume yet: `resume` alone creates the file.
            await #expect(throws: SMBFileTransferErrors.transferCancelled) {
                try await client.upload(from: local, to: remote, resume: true, atomic: false, maxBlockSize: 8) {
                    transferred, _, _, _ in transferred < 16
                }
            }
            #expect(try await client.stat(path: remote).size == 16)

            let totals = SendableBox<Set<FileSize>>([])
            try await client.upload(from: local, to: remote, resume: true, atomic: atomic) { _, total, _, _ in
                totals.value.insert(total)
                return true
            }
            #expect(totals.value == [16])
            #expect(try await client.loadFile(path: remote) == Self.content)

            // Complete already: nothing moves, and nothing is reported.
            try await client.upload(from: local, to: remote, resume: true, atomic: atomic) { _, _, _, _ in false }
            #expect(try await client.loadFile(path: remote) == Self.content)
        }
    }

    @Test("download refuses an existing local file and leaves it untouched", arguments: [true, false])
    func downloadRefusesExisting(atomic: Bool) async throws {
        try await withFixture { client, remote, local in
            try Self.old.write(to: local)
            try await client.dumpToFile(Self.content, path: remote)

            await #expect(throws: SMBFileTransferErrors.localFileAlreadyExists(path: local.path)) {
                try await client.download(from: remote, to: local, atomic: atomic) { _, _, _, _ in true }
            }
            #expect(try Data(contentsOf: local) == Self.old)
        }
    }

    @Test("download never replaces a local file that appears while it runs")
    func downloadRefusesFileThatAppears() async throws {
        try await withFixture { client, remote, local in
            try await client.dumpToFile(Self.content, path: remote)

            await #expect(throws: SMBFileTransferErrors.localFileAlreadyExists(path: local.path)) {
                try await client.download(from: remote, to: local, maxBlockSize: 8) { transferred, _, _, _ in
                    if transferred == 8 {
                        try? Self.old.write(to: local)
                    }
                    return true
                }
            }
            #expect(try Data(contentsOf: local) == Self.old)
            let directory = local.deletingLastPathComponent().path
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory) == [local.lastPathComponent])
        }
    }

    @Test("download overwrites when asked to", arguments: [true, false])
    func downloadOverwrites(atomic: Bool) async throws {
        try await withFixture { client, remote, local in
            try Data(repeating: 0xEE, count: 64).write(to: local)
            try await client.dumpToFile(Self.content, path: remote)

            try await client.download(from: remote, to: local, overwrite: true, atomic: atomic) { _, _, _, _ in true }
            #expect(try Data(contentsOf: local) == Self.content)
        }
    }

    @Test("download resumes from the size of the local file", arguments: [true, false])
    func downloadResumes(atomic: Bool) async throws {
        try await withFixture { client, remote, local in
            try await client.dumpToFile(Self.content, path: remote)

            await #expect(throws: SMBFileTransferErrors.transferCancelled) {
                try await client.download(from: remote, to: local, resume: true, atomic: false, maxBlockSize: 8) {
                    transferred, _, _, _ in transferred < 16
                }
            }
            #expect(try Data(contentsOf: local) == Self.content.prefix(16))

            let totals = SendableBox<Set<FileSize>>([])
            try await client.download(from: remote, to: local, resume: true, atomic: atomic) { _, total, _, _ in
                totals.value.insert(total)
                return true
            }
            #expect(totals.value == [16])
            #expect(try Data(contentsOf: local) == Self.content)

            try await client.download(from: remote, to: local, resume: true, atomic: atomic) { _, _, _, _ in false }
            #expect(try Data(contentsOf: local) == Self.content)
        }
    }

    @Test("a stopped atomic overwrite keeps the previous file")
    func stoppedAtomicOverwriteKeepsPrevious() async throws {
        try await withFixture { client, remote, local in
            try Self.content.write(to: local)
            try await client.dumpToFile(Self.old, path: remote)

            await #expect(throws: SMBFileTransferErrors.transferCancelled) {
                try await client
                    .upload(from: local, to: remote, overwrite: true, maxBlockSize: 8) { _, _, _, _ in false }
            }
            #expect(try await client.loadFile(path: remote) == Self.old)
            #expect(try await names(beside: remote, on: client).count == 1)
        }
    }

    @Test("missing sources and directories are reported as such")
    func missingSourcesAndDirectories() async throws {
        try await withFixture { client, remote, local in
            await #expect(throws: SMBFileTransferErrors.localFileNotFound) {
                try await client.upload(from: local, to: remote) { _, _, _, _ in true }
            }
            await #expect(throws: SMBFileTransferErrors.remoteFileNotFound(path: remote)) {
                try await client.download(from: remote, to: local) { _, _, _, _ in true }
            }

            try Self.content.write(to: local)
            try await client.createDirectory(path: remote)
            for resume in [true, false] {
                await #expect(throws: SMBFileTransferErrors.remotePathIsADirectory(path: remote)) {
                    try await client.upload(from: local, to: remote, resume: resume) { _, _, _, _ in true }
                }
            }
            await #expect(throws: SMBFileTransferErrors.remotePathIsADirectory(path: remote)) {
                try await client.download(from: remote, to: local, overwrite: true) { _, _, _, _ in true }
            }
        }
    }

    @Test("stream upload refuses an existing remote file unless asked to overwrite it")
    func streamUploadDestination() async throws {
        try await withFixture { client, remote, _ in
            try await client.dumpToFile(Self.old, path: remote)

            await #expect(throws: SMBFileTransferErrors.remoteFileAlreadyExists(path: remote)) {
                try await client.upload(from: InputStream(data: Self.content), to: remote) { _, _, _, _ in true }
            }
            #expect(try await client.loadFile(path: remote) == Self.old)

            try await client.upload(from: InputStream(data: Self.content), to: remote, overwrite: true) { _, _, _, _ in
                true
            }
            #expect(try await client.loadFile(path: remote) == Self.content)
        }
    }

    @Test("a block size of zero, or one that does not fit in Int, is rejected", arguments: [0, UInt64.max])
    func invalidBlockSize(maxBlockSize: UInt64) async throws {
        try await withFixture { client, remote, local in
            try Self.content.write(to: local)

            await #expect(throws: SMBError.invalidArgument(
                cause: .blockSizeMustBePositiveAndFitInInt,
                onOperation: .smbClientTransferBlockSize
            )) {
                try await client.upload(from: local, to: remote, maxBlockSize: maxBlockSize) { _, _, _, _ in true }
            }
            let existence = try await client.itemExists(path: remote)
            #expect(existence == .false)
        }
    }

    @Test("openFile requires read or write")
    func openFileRequiresAccess() async throws {
        try await withFixture { client, remote, _ in
            await #expect(throws: SMBError.invalidArgument(
                cause: .openFlagsMustIncludeReadOrWrite,
                onOperation: .smb2Open
            )) {
                _ = try await client.openFile([.create], path: remote)
            }
            let existence = try await client.itemExists(path: remote)
            #expect(existence == .false)
        }
    }

    /// Runs `body` with a client, a remote path in a directory of its own, and a local URL in one too. Neither exists.
    private func withFixture(_ body: (SMBClient, String, URL) async throws -> Void) async throws {
        let client = try await SMBClient(SMBLocation(host: testServerHost), share: TestShare.public)
        let directory = uniquePath("transfer-destination")
        let localDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: localDirectory)
            try? await client.delete(path: directory)
            try? await client.close()
        }
        try await client.createDirectory(path: directory)
        try FileManager.default.createDirectory(at: localDirectory, withIntermediateDirectories: true)
        try await body(client, directory + "/file.bin", localDirectory.appendingPathComponent("file.bin"))
    }

    /// The names in the directory of `path`.
    private func names(beside path: String, on client: SMBClient) async throws -> [String] {
        try await client.listDirectory(path: String(path.dropLast("/file.bin".count))).map(\.name)
            .filter { $0 != "." && $0 != ".." }
    }
}
