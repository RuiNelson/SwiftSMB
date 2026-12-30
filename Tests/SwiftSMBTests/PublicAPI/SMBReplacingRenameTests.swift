@testable import SwiftSMB
import Foundation
import Testing

/// `rename(from:to:overwrite:)`, and the atomic uploads that replace their destination with it.
@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBReplacingRenameTests {
    private static let old = Data("OLD".utf8)
    private static let new = Data("NEW CONTENT".utf8)

    @Test("a rename refuses an existing destination unless asked to replace it")
    func refusesUnlessAsked() async throws {
        try await withFixture { client, directory in
            let (from, to) = try await makeFiles(client, directory)

            for overwrite in [nil, false] as [Bool?] {
                let error = await #expect(throws: SMBError.self) {
                    if let overwrite {
                        try await client.rename(from: from, to: to, overwrite: overwrite)
                    }
                    else {
                        try await client.rename(from: from, to: to)
                    }
                }
                #expect(error?.ntStatus == .objectNameCollision)
            }
            #expect(try await client.loadFile(path: from) == Self.new)
            #expect(try await client.loadFile(path: to) == Self.old)
        }
    }

    @Test("a rename replaces the file at its destination when asked to")
    func replaces() async throws {
        try await withFixture { client, directory in
            let (from, to) = try await makeFiles(client, directory)

            try await client.rename(from: from, to: to, overwrite: true)
            #expect(try await client.loadFile(path: to) == Self.new)
            #expect(try await client.stat(path: from) == nil)

            // With nothing to replace, it is a plain rename, also into another directory and with a name that is not
            // ASCII.
            let other = "\(directory)/pasta/ação 📷.bin"
            try await client.createDirectory(path: "\(directory)/pasta")
            try await client.rename(from: to, to: other, overwrite: true)
            #expect(try await client.loadFile(path: other) == Self.new)
            #expect(try await client.stat(path: to) == nil)
        }
    }

    @Test("a rename never replaces a directory")
    func refusesDirectory() async throws {
        try await withFixture { client, directory in
            let (from, _) = try await makeFiles(client, directory)
            let folder = "\(directory)/folder"
            try await client.createDirectory(path: folder)

            let error = await #expect(throws: SMBError.self) {
                try await client.rename(from: from, to: folder, overwrite: true)
            }
            #expect(error?.isRefusalToReplace == true)
            #expect(try await client.statDirectory(path: folder) != nil)
            #expect(try await client.loadFile(path: from) == Self.new)
        }
    }

    @Test("a replacing rename of a missing file reports it as missing, and keeps the destination")
    func missingSource() async throws {
        try await withFixture { client, directory in
            let (_, to) = try await makeFiles(client, directory)

            let error = await #expect(throws: SMBError.self) {
                try await client.rename(from: "\(directory)/missing", to: to, overwrite: true)
            }
            #expect(error?.isNotFound == true)
            #expect(error?.isRefusalToReplace == false)
            #expect(try await client.loadFile(path: to) == Self.old)
        }
    }

    @Test("a rename does not replace a file another client has open, and leaves both files as they were")
    func refusesOpenDestination() async throws {
        try await withFixture { client, directory in
            let (from, to) = try await makeFiles(client, directory)
            let other = try await client.fork()
            defer { try? await other.close() }
            let held = try await other.openFile([.read], path: to)

            let error = await #expect(throws: SMBError.self) {
                try await client.rename(from: from, to: to, overwrite: true)
            }
            #expect(error?.isRefusalToReplace == true)
            #expect(try await client.loadFile(path: from) == Self.new)
            #expect(try await client.loadFile(path: to) == Self.old)

            try await held.close()
            try await client.rename(from: from, to: to, overwrite: true)
            #expect(try await client.loadFile(path: to) == Self.new)
        }
    }

    @Test("another client finds a file at the destination while it is replaced over and over")
    func destinationStaysInPlace() async throws {
        try await withFixture { client, directory in
            let (from, to) = try await makeFiles(client, directory)
            let other = try await client.fork()
            defer { try? await other.close() }

            let watching = Task {
                var missing = 0
                var total = 0
                while !Task.isCancelled {
                    total += 1
                    if try await other.stat(path: to) == nil {
                        missing += 1
                    }
                }
                return (missing, total)
            }
            defer { watching.cancel() }

            var replaced = 0
            for _ in 0 ..< 150 {
                try await client.dumpToFile(Self.new, path: from)
                do {
                    try await client.rename(from: from, to: to, overwrite: true)
                    replaced += 1
                }
                catch let error as SMBError where error.isRefusalToReplace {
                    // The other client had it open just then.
                }
            }
            watching.cancel()
            let (missing, total) = try await watching.value

            #expect(replaced > 100)
            #expect(total > 100)
            // Samba itself loses the race between finding a name and opening it now and then (about 1 in 300). Moving
            // the old file away first showed in 1 of 10.
            #expect(missing * 25 <= total, "missing in \(missing) of \(total)")
        }
    }

    // MARK: Uploads

    @Test("an atomic upload replaces its destination with a single rename", arguments: [true, false])
    func uploadReplacesInOneStep(resume: Bool) async throws {
        try await withFixture { client, directory in
            let to = "\(directory)/to"
            try await client.dumpToFile(Self.new.prefix(4), path: to)
            let cache = RecordingCache()
            client.attachCache(cache)

            try await withLocalFile(Self.new) { local in
                try await client.upload(from: local, to: to, resume: resume, overwrite: !resume)
            }
            client.detachCache()

            let destinations = await cache.events.compactMap { event -> String? in
                if case let .didRename(_, to) = event { to } else { nil }
            }
            #expect(destinations == [to])
            #expect(try await client.loadFile(path: to) == Self.new)
            #expect(try await client.listDirectory(path: directory).map(\.name) == ["to"])
            #expect(await cache.requestContractViolations() == [])
        }
    }

    @Test("an atomic upload moves the old file away when the server refuses to replace it")
    func uploadFallsBackToBackup() async throws {
        try await withFixture { client, directory in
            let to = "\(directory)/to"
            try await client.dumpToFile(Self.old, path: to)

            // Open with delete sharing, as Windows programs may leave a file: it can be renamed, but not replaced.
            try await withFileHeldOpen(at: to) {
                let cache = RecordingCache()
                client.attachCache(cache)
                try await withLocalFile(Self.new) { local in
                    try await client.upload(from: local, to: to, overwrite: true)
                }
                client.detachCache()

                let renames = await cache.events.compactMap { event -> (from: String, to: String)? in
                    if case let .didRename(from, to) = event { (from, to) } else { nil }
                }
                #expect(renames.count == 2)
                #expect(renames.first?.from == to)
                #expect(renames.last?.to == to)
            }
            #expect(try await client.loadFile(path: to) == Self.new)
            #expect(try await client.listDirectory(path: directory).map(\.name) == ["to"])
        }
    }

    @Test("an atomic upload that can neither replace nor move the old file leaves it, and no temporary file")
    func uploadFailsOnLockedDestination() async throws {
        try await withFixture { client, directory in
            let to = "\(directory)/to"
            try await client.dumpToFile(Self.old, path: to)
            let other = try await client.fork()
            defer { try? await other.close() }
            let held = try await other.openFile([.read], path: to)

            try await withLocalFile(Self.new) { local in
                await #expect(throws: SMBError.self) {
                    try await client.upload(from: local, to: to, overwrite: true)
                }
            }
            try await held.close()
            #expect(try await client.loadFile(path: to) == Self.old)
            #expect(try await client.listDirectory(path: directory).map(\.name) == ["to"])
        }
    }

    @Test("an atomic upload refuses a directory that takes the place of its destination while it runs")
    func uploadRefusesDirectoryThatAppears() async throws {
        try await withFixture { client, directory in
            let to = "\(directory)/to"
            try await client.dumpToFile(Self.old, path: to)

            try await withLocalFile(Self.new) { local in
                await #expect(throws: SMBFileTransferErrors.remotePathIsADirectory(path: to)) {
                    try await client.upload(from: local, to: to, overwrite: true) { _, _, _, _ in
                        try? await client.deleteFile(path: to)
                        try? await client.createDirectory(path: to)
                        return true
                    }
                }
            }
            #expect(try await client.statDirectory(path: to) != nil)
            #expect(try await client.listDirectory(path: directory).map(\.name) == ["to"])
        }
    }

    // MARK: Cache

    @Test("what the cache holds of a replaced file gives way to the file that took its place")
    func cacheFollowsReplacement() async throws {
        try await withFixture { client, directory in
            let (from, to) = try await makeFiles(client, directory)
            let cache = SMBReferenceCache(
                storage: SMBCache.InMemoryStorage(byteBudget: 1 << 20),
                configuration: .init()
            )
            client.attachCache(cache)

            #expect(try await client.loadFile(path: to) == Self.old)
            #expect(try await client.loadFile(path: from) == Self.new)
            #expect(try await client.stat(path: to)?.size == FileSize(Self.old.count))
            #expect(try await client.listDirectory(path: directory).count == 2)

            try await client.rename(from: from, to: to, overwrite: true)
            #expect(try await client.loadFile(path: to) == Self.new)
            #expect(try await client.stat(path: to)?.size == FileSize(Self.new.count))
            #expect(try await client.stat(path: from) == nil)
            #expect(try await client.listDirectory(path: directory).map(\.name) == ["to"])
        }
    }

    // MARK: Fixtures

    /// Runs `body` with a client and a new directory of its own on the public share.
    private func withFixture(_ body: (SMBClient, String) async throws -> Void) async throws {
        let client = try await SMBClient(SMBLocation(host: testServerHost), share: TestShare.public)
        let directory = uniquePath("replacing-rename")
        defer {
            try? await client.delete(path: directory)
            try? await client.close()
        }
        try await client.createDirectory(path: directory)
        try await body(client, directory)
    }

    /// Creates a file with the new contents and one with the old, and returns their paths.
    private func makeFiles(_ client: SMBClient, _ directory: String) async throws -> (from: String, to: String) {
        let from = "\(directory)/from"
        let to = "\(directory)/to"
        try await client.dumpToFile(Self.new, path: from)
        try await client.dumpToFile(Self.old, path: to)
        return (from, to)
    }

    private func withLocalFile(_ contents: Data, _ body: (URL) async throws -> Void) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try contents.write(to: url)
        try await body(url)
    }
}
