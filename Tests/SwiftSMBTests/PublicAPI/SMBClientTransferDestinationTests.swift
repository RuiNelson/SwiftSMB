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
                try await client.upload(from: local, to: remote, bufferSize: 8) { transferred, _, _, _ in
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
                try await client.upload(from: local, to: remote, resume: true, atomic: false, bufferSize: 8) {
                    transferred, _, _, _ in transferred < 16
                }
            }
            #expect(try await client.stat(path: remote)?.size == 16)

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
                try await client.download(from: remote, to: local, bufferSize: 8) { transferred, _, _, _ in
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

    /// Where a local link beside the destination of a download leads.
    enum LinkTarget: String, CaseIterable {
        case existingFile = "target.bin"
        case missingFile = "missing.bin"
        case missingDirectory = "missing/target.bin"
        case itself = "file.bin"

        /// Whether a download that is not atomic writes to the target instead of replacing the link.
        var isWritable: Bool { self == .existingFile || self == .missingFile }
    }

    @Test("download refuses a local link before it transfers anything", arguments: LinkTarget.allCases, [true, false])
    func downloadRefusesLink(target: LinkTarget, atomic: Bool) async throws {
        try await withLinkFixture(to: target) { client, remote, local in
            let calls = SendableBox(0)
            await #expect(throws: SMBFileTransferErrors.localFileAlreadyExists(path: local.path)) {
                try await client.download(from: remote, to: local, atomic: atomic) { _, _, _, _ in
                    calls.value += 1
                    return true
                }
            }
            #expect(calls.value == 0)
            #expect(linkDestination(of: local) == target.rawValue)
        }
    }

    @Test(
        "download overwrites a local link: atomically the link itself, otherwise its target if possible",
        arguments: LinkTarget.allCases,
        [true, false]
    )
    func downloadOverwritesLink(target: LinkTarget, atomic: Bool) async throws {
        // With nothing to resume, `resume` changes nothing.
        for resume in target == .existingFile ? [false] : [false, true] {
            try await withLinkFixture(to: target) { client, remote, local in
                try await client.download(from: remote, to: local, resume: resume, overwrite: true, atomic: atomic) {
                    _, _, _, _ in true
                }
                #expect(try Data(contentsOf: local) == Self.content)
                if !atomic, target.isWritable {
                    #expect(linkDestination(of: local) == target.rawValue)
                }
                else {
                    #expect(linkDestination(of: local) == nil)
                    if target == .existingFile {
                        let targetURL = local.deletingLastPathComponent().appendingPathComponent(target.rawValue)
                        #expect(try Data(contentsOf: targetURL) == Self.old)
                    }
                }
                #expect(try temporaryFiles(beside: local).isEmpty)
            }
        }
    }

    @Test("a stopped download keeps the local link", arguments: LinkTarget.allCases, [true, false])
    func stoppedDownloadKeepsLink(target: LinkTarget, atomic: Bool) async throws {
        try await withLinkFixture(to: target) { client, remote, local in
            await #expect(throws: SMBFileTransferErrors.transferCancelled) {
                try await client.download(from: remote, to: local, overwrite: true, atomic: atomic, bufferSize: 8) {
                    transferred, _, _, _ in transferred < 16
                }
            }
            #expect(linkDestination(of: local) == target.rawValue)
            #expect(try temporaryFiles(beside: local).isEmpty)
            guard !atomic, target.isWritable else { return }

            #expect(try Data(contentsOf: local) == Self.content.prefix(16))
            try await client.download(from: remote, to: local, resume: true, atomic: false) { _, _, _, _ in true }
            #expect(try Data(contentsOf: local) == Self.content)
            #expect(linkDestination(of: local) == target.rawValue)
        }
    }

    @Test("an atomic download resumes from a local link and replaces it")
    func downloadResumesLink() async throws {
        try await withLinkFixture(to: .existingFile) { client, remote, local in
            try await client.download(from: remote, to: local, resume: true) { _, _, _, _ in true }
            #expect(try Data(contentsOf: local) == Self.old + Self.content.dropFirst(Self.old.count))
            #expect(linkDestination(of: local) == nil)
        }
    }

    @Test("download refuses a local link to a directory", arguments: [true, false])
    func downloadRefusesLinkToDirectory(atomic: Bool) async throws {
        try await withFixture { client, remote, local in
            try await client.dumpToFile(Self.content, path: remote)
            try FileManager.default.createSymbolicLink(atPath: local.path, withDestinationPath: ".")
            let error = await #expect(throws: SMBError.self) {
                try await client.download(from: remote, to: local, overwrite: true, atomic: atomic) { _, _, _, _ in
                    true
                }
            }
            #expect(error == .posix(
                code: POSIXErrorCode.EISDIR.rawValue,
                operation: "SMBClient.download",
                message: "Local destination is a directory"
            ))
            #expect(linkDestination(of: local) == ".")
        }
    }

    @Test("download resumes from the size of the local file", arguments: [true, false])
    func downloadResumes(atomic: Bool) async throws {
        try await withFixture { client, remote, local in
            try await client.dumpToFile(Self.content, path: remote)

            await #expect(throws: SMBFileTransferErrors.transferCancelled) {
                try await client.download(from: remote, to: local, resume: true, atomic: false, bufferSize: 8) {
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
                    .upload(from: local, to: remote, overwrite: true, bufferSize: 8) { _, _, _, _ in false }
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

    @Test("openFile requires read or write")
    func openFileRequiresAccess() async throws {
        try await withFixture { client, remote, _ in
            await #expect(throws: SMBError.invalidArgument(
                .openFlagsMustIncludeReadOrWrite,
                operation: "SMBClient.openFile"
            )) {
                _ = try await client.openFile([.create], path: remote)
            }
            let stat = try await client.stat(path: remote)
            #expect(stat == nil)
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

    /// Like ``withFixture(_:)``, but with a remote file, and a local link to `target` at the local URL.
    private func withLinkFixture(
        to target: LinkTarget,
        _ body: (SMBClient, String, URL) async throws -> Void
    ) async throws {
        try await withFixture { client, remote, local in
            try await client.dumpToFile(Self.content, path: remote)
            if target == .existingFile {
                try Self.old.write(to: local.deletingLastPathComponent().appendingPathComponent(target.rawValue))
            }
            try FileManager.default.createSymbolicLink(atPath: local.path, withDestinationPath: target.rawValue)
            try await body(client, remote, local)
        }
    }

    /// Where the link at `url` leads, or `nil` if there is no link.
    private func linkDestination(of url: URL) -> String? {
        try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)
    }

    private func temporaryFiles(beside url: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
            .filter { $0.hasSuffix(".tmp") }
    }

    /// The names in the directory of `path`.
    private func names(beside path: String, on client: SMBClient) async throws -> [String] {
        try await client.listDirectory(path: String(path.dropLast("/file.bin".count))).map(\.name)
    }
}
