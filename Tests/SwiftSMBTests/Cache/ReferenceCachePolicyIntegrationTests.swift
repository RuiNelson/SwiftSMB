@testable import SwiftSMB
import Foundation
import Testing

/// Every documented trust policy and metadata policy of ``SMBReferenceCache``, through a real connection on the test
/// server, against changes made by a connection the cache does not hear from.
///
/// Samba updates a file's change time on every write, and does not let a client set it back, so a stat tells every
/// version of a file apart: what the policies differ in is when a stat, or a check, is made.
@Suite(
    "ReferenceCache: trust and metadata policies through a live connection",
    .tags(.integration),
    .serverConcurrencyLimit,
    .serialized
)
struct ReferenceCachePolicyIntegrationTests {
    static let payload = cachePayload(byteCount: 40000)
    static let marker = Data(repeating: 0xEE, count: 1000)
    static let changed = overwritten(payload, at: 20000, with: marker)

    /// Writes the payload, opens it through the cached connection and reads it whole, so the cache holds it, then has a
    /// connection the cache does not hear from change it in place, keeping its size.
    ///
    /// - Returns: The handle, still open.
    private static func cacheThenChangeElsewhere(
        _ connections: CachedConnections,
        path: String
    ) async throws -> SMBFile {
        try await writeRemote(connections.truth, path, payload)
        let handle = try await connections.connection.openFile([.read], path: path)
        #expect(try await handle.pread(upTo: FileSize(payload.count), at: 0) == payload)
        #expect(try await handle.pread(upTo: FileSize(payload.count), at: 0) == payload)
        #expect(connections.gated.hits > 0)

        try await overwriteRemote(connections.truth, path, at: 20000, with: marker)
        return handle
    }

    // MARK: Trust policies

    @Test("trustReports: a file kept open misses a change made elsewhere until it is stat'ed or opened anew")
    func trustReports() async throws {
        try await withCachedConnections(.init(trustPolicy: .trustReports)) { connections in
            let path = "\(connections.directory)/file.bin"
            let handle = try await Self.cacheThenChangeElsewhere(connections, path: path)

            // Documented: without a check, nothing stats the file while it stays open.
            #expect(try await handle.pread(upTo: 40000, at: 0) == Self.payload)

            // Opening it anew stats it, which shows the new version.
            #expect(try await readRemote(connections.connection, path) == Self.changed)

            // So does a stat of the open file.
            _ = try await handle.stat
            #expect(try await handle.pread(upTo: 40000, at: 0) == Self.changed)
            try await handle.close()
        }
    }

    @Test("statOnServer with an interval of zero: a file kept open sees a change made elsewhere at its next read")
    func statOnServerEveryRead() async throws {
        try await withCachedConnections(.init(trustPolicy: .statOnServer, revalidationInterval: 0)) { connections in
            let path = "\(connections.directory)/file.bin"
            let handle = try await Self.cacheThenChangeElsewhere(connections, path: path)

            #expect(try await handle.pread(upTo: 40000, at: 0) == Self.changed)
            #expect(await connections.cache.cachedRanges(path: path) == [0 ..< 40000])
            #expect(try await handle.pread(upTo: 40000, at: 0) == Self.changed)
            try await handle.close()
        }
    }

    @Test("statOnServer without an interval: checked once per stat, so a file kept open misses later changes")
    func statOnServerOncePerStat() async throws {
        try await withCachedConnections(.init(trustPolicy: .statOnServer, revalidationInterval: nil)) { connections in
            let path = "\(connections.directory)/file.bin"
            let handle = try await Self.cacheThenChangeElsewhere(connections, path: path)

            // The stat made when the file was opened was its check.
            #expect(try await handle.pread(upTo: 40000, at: 0) == Self.payload)

            // The next stat makes it due again.
            _ = try await handle.stat
            #expect(try await handle.pread(upTo: 40000, at: 0) == Self.changed)
            try await handle.close()
        }
    }

    @Test("statOnServer with an interval: a check stays good for the interval, and the next one sees the change")
    func statOnServerWithAnInterval() async throws {
        try await withCachedConnections(.init(trustPolicy: .statOnServer, revalidationInterval: 1)) { connections in
            let path = "\(connections.directory)/file.bin"
            let handle = try await Self.cacheThenChangeElsewhere(connections, path: path)

            try await Task.sleep(for: .milliseconds(1200))
            #expect(try await handle.pread(upTo: 40000, at: 0) == Self.changed)
            try await handle.close()
        }
    }

    @Test("sampleBlocks with an interval of zero: a file kept open sees a change made elsewhere at its next read")
    func sampleBlocks() async throws {
        let configuration = SMBReferenceCache.Configuration(
            trustPolicy: .sampleBlocks(count: 3),
            revalidationInterval: 0
        )
        try await withCachedConnections(configuration) { connections in
            let path = "\(connections.directory)/file.bin"
            let handle = try await Self.cacheThenChangeElsewhere(connections, path: path)

            #expect(try await handle.pread(upTo: 40000, at: 0) == Self.changed)

            // Checked and unchanged, the bytes are handed out again.
            let hits = connections.gated.hits
            #expect(try await handle.pread(upTo: 40000, at: 0) == Self.changed)
            #expect(connections.gated.hits > hits)
            try await handle.close()
        }
    }

    @Test(
        "every trust policy: changes through the connection and its fork are never missed",
        arguments: [
            SMBReferenceCache.TrustPolicy.trustReports,
            .statOnServer,
            .sampleBlocks(count: 2, scan: .startToEnd),
        ]
    )
    func changesThroughTheConnection(policy: SMBReferenceCache.TrustPolicy) async throws {
        try await withCachedConnections(.init(trustPolicy: policy, revalidationInterval: nil)) { connections in
            let path = "\(connections.directory)/file.bin"
            try await writeRemote(connections.truth, path, Self.payload)
            let handle = try await connections.connection.openFile([.read], path: path)
            #expect(try await handle.pread(upTo: 40000, at: 0) == Self.payload)

            try await overwriteRemote(connections.fork, path, at: 20000, with: Self.marker)
            #expect(try await handle.pread(upTo: 40000, at: 0) == Self.changed)

            try await connections.connection.truncateFile(path: path, toSize: 100)
            #expect(try await handle.pread(upTo: 40000, at: 0) == Self.payload.prefix(100))
            try await handle.close()
        }
    }

    // MARK: Metadata policies

    @Test("neverAnswer: every stat and listing goes to the server")
    func neverAnswer() async throws {
        try await withCachedConnections(.init(metadata: .neverAnswer)) { connections in
            let path = "\(connections.directory)/file.bin"
            try await writeRemote(connections.truth, path, Self.payload)
            #expect(try await connections.connection.stat(path: path)?.size == 40000)
            _ = try await connections.connection.listDirectory(path: connections.directory)

            try await connections.truth.truncateFile(path: path, toSize: 10)
            try await writeRemote(connections.truth, "\(connections.directory)/new.bin", Self.marker)

            #expect(try await connections.connection.stat(path: path)?.size == 10)
            let names = try await connections.connection.listDirectory(path: connections.directory).map(\.name)
            #expect(Set(names).isSuperset(of: ["file.bin", "new.bin"]))
        }
    }

    @Test("answer without missing: stats and listings stored are answered, absences are always asked")
    func answerWithoutMissing() async throws {
        let configuration = SMBReferenceCache.Configuration(metadata: .answer(for: 60, includingMissing: false))
        try await withCachedConnections(configuration) { connections in
            let path = "\(connections.directory)/file.bin"
            let missing = "\(connections.directory)/missing.bin"
            try await writeRemote(connections.truth, path, Self.payload)
            #expect(try await connections.connection.stat(path: path)?.size == 40000)
            #expect(try await connections.connection.stat(path: missing) == nil)

            try await connections.truth.truncateFile(path: path, toSize: 10)
            try await writeRemote(connections.truth, missing, Self.marker)

            // Documented: changes made elsewhere go unnoticed while the answer is young.
            #expect(try await connections.connection.stat(path: path)?.size == 40000)
            // Absences are never answered from the cache.
            #expect(try await connections.connection.statFile(path: missing) != nil)

            // A change through the fork is never missed.
            try await connections.fork.truncateFile(path: path, toSize: 20)
            #expect(try await connections.connection.stat(path: path)?.size == 20)
        }
    }

    @Test("answer with missing: absences are answered too, and changes through the connection are never missed")
    func answerWithMissing() async throws {
        let configuration = SMBReferenceCache.Configuration(metadata: .answer(for: 60, includingMissing: true))
        try await withCachedConnections(configuration) { connections in
            let missing = "\(connections.directory)/missing.bin"
            #expect(try await connections.connection.stat(path: missing) == nil)

            // Documented: an item created elsewhere looks missing while the answer is young.
            try await writeRemote(connections.truth, missing, Self.marker)
            #expect(try await connections.connection.stat(path: missing) == nil)

            try await connections.fork.truncateFile(path: missing, toSize: 5)
            #expect(try await connections.connection.statFile(path: missing) != nil)
            #expect(try await connections.connection.stat(path: missing)?.size == 5)

            // A listing stored is answered, and a delete through the connection drops it.
            let listed = try await connections.connection.listDirectory(path: connections.directory)
            #expect(listed.map(\.name).contains("missing.bin"))
            try await connections.connection.deleteFile(path: missing)
            let after = try await connections.connection.listDirectory(path: connections.directory)
            #expect(!after.map(\.name).contains("missing.bin"))
            #expect(try await connections.connection.stat(path: missing) == nil)
        }
    }

    @Test("listings answered under another case of the path match those of the server", arguments: [false, true])
    func listingsUnderAnotherCase(recursive: Bool) async throws {
        let configuration = SMBReferenceCache.Configuration(
            metadata: .answer(for: 60, includingMissing: true),
            pathMatching: .caseInsensitive
        )
        try await withCachedConnections(configuration) { connections in
            let (client, truth) = (connections.connection, connections.truth)
            let tree = "\(connections.directory)/Anna"
            try await truth.createDirectory(path: tree)
            try await truth.createDirectory(path: "\(tree)/Inbox")
            try await writeRemote(truth, "\(tree)/Inbox/Welcome.txt", Self.marker)

            /// Expects `client` to list `path` as the server does, down to the bytes of the names and paths.
            func expectSameListing(_ path: String) async throws {
                let cached = try await client.listDirectory(path: path, recursive: recursive)
                let held = try await truth.listDirectory(path: path, recursive: recursive)
                // Not the whole stats: listing a directory changes its access time.
                #expect(cached.map(\.stat.inode) == held.map(\.stat.inode), "\(path)")
                #expect(cached.map { Array($0.name.utf8) } == held.map { Array($0.name.utf8) }, "\(path)")
                #expect(cached.map { Array($0.path.utf8) } == held.map { Array($0.path.utf8) }, "\(path)")
            }

            // The subdirectory is first listed under a case that neither the server nor the recursion uses.
            _ = try await client.listDirectory(path: "\(connections.directory)/ANNA/INBOX")
            _ = try await client.listDirectory(path: "\(connections.directory)/ANNA", recursive: recursive)
            for path in [tree, "\(connections.directory)/anna", "\(tree)/Inbox", "\(tree)/inbox"] {
                try await expectSameListing(path)
            }

            // Renamed while its listing is cached.
            try await client.rename(from: "\(tree)/Inbox", to: "\(tree)/INBOX")
            for path in [tree, "\(tree)/inbox", "\(tree)/INBOX"] {
                try await expectSameListing(path)
            }
        }
    }

    @Test("a recursive delete removes what others created since the cached listings, at every level")
    func deleteWithStaleListings() async throws {
        let configuration = SMBReferenceCache.Configuration(metadata: .answer(for: 60, includingMissing: true))
        try await withCachedConnections(configuration) { connections in
            let tree = "\(connections.directory)/tree"
            let subdirectory = "\(tree)/sub"
            try await connections.truth.createDirectory(path: tree)
            try await connections.truth.createDirectory(path: subdirectory)
            try await writeRemote(connections.truth, "\(tree)/old.bin", Self.marker)
            _ = try await connections.connection.listDirectory(path: tree, recursive: true)

            try await writeRemote(connections.truth, "\(tree)/new.bin", Self.marker)
            try await writeRemote(connections.truth, "\(subdirectory)/new.bin", Self.marker)
            // The cache still answers with the listings from before.
            let listed = try await connections.connection.listDirectory(path: tree, recursive: true).map(\.name)
            #expect(Set(listed) == ["old.bin", "sub"])

            try await connections.connection.delete(path: tree)
            #expect(try await connections.truth.stat(path: tree) == nil)
            #expect(try await connections.connection.stat(path: tree) == nil)
        }
    }

    @Test("creating a directory ignores stale answers about it and about its parent")
    func createDirectoryWithStaleStats() async throws {
        let configuration = SMBReferenceCache.Configuration(metadata: .answer(for: 60, includingMissing: true))
        try await withCachedConnections(configuration) { connections in
            let (client, truth) = (connections.connection, connections.truth)

            let deleted = "\(connections.directory)/deleted"
            try await truth.createDirectory(path: deleted)
            #expect(try await client.statDirectory(path: deleted) != nil)
            try await truth.deleteDirectory(path: deleted)
            #expect(try await client.statDirectory(path: deleted) != nil)
            try await client.createDirectory(path: deleted)
            #expect(try await truth.statDirectory(path: deleted) != nil)

            let parent = "\(connections.directory)/parent"
            try await truth.createDirectory(path: parent)
            #expect(try await client.statDirectory(path: parent) != nil)
            try await truth.deleteDirectory(path: parent)
            try await client.createDirectory(path: "\(parent)/child", makePath: true)
            #expect(try await truth.statDirectory(path: "\(parent)/child") != nil)

            let file = "\(connections.directory)/file"
            try await writeRemote(truth, file, Self.marker)
            #expect(try await client.statFile(path: file) != nil)
            try await truth.deleteFile(path: file)
            try await client.createDirectory(path: file)
            #expect(try await truth.statDirectory(path: file) != nil)

            // Created by others since: that is success, and the cache no longer takes it for missing.
            let created = "\(connections.directory)/created"
            #expect(try await client.stat(path: created) == nil)
            try await truth.createDirectory(path: created)
            try await client.createDirectory(path: created)
            #expect(try await client.statDirectory(path: created) != nil)
        }
    }

    @Test("an upload ignores stale answers about its destination and about its parent")
    func uploadWithStaleStats() async throws {
        let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: local) }
        try Self.marker.write(to: local)

        let configuration = SMBReferenceCache.Configuration(metadata: .answer(for: 60, includingMissing: true))
        try await withCachedConnections(configuration) { connections in
            let (client, truth) = (connections.connection, connections.truth)

            let parent = "\(connections.directory)/parent"
            try await truth.createDirectory(path: parent)
            #expect(try await client.statDirectory(path: parent) != nil)
            try await truth.deleteDirectory(path: parent)
            await #expect(throws: SMBFileTransferErrors.remoteDirectoryNotFound(path: parent)) {
                try await client.upload(from: local, to: "\(parent)/file", makePath: false)
            }

            let newParent = "\(connections.directory)/new-parent"
            try await truth.createDirectory(path: newParent)
            #expect(try await client.statDirectory(path: newParent) != nil)
            try await truth.deleteDirectory(path: newParent)
            try await client.upload(from: local, to: "\(newParent)/file", makePath: true)
            #expect(try await truth.loadFile(path: "\(newParent)/file") == Self.marker)

            let deleted = "\(connections.directory)/deleted"
            try await writeRemote(truth, deleted, Self.payload)
            #expect(try await client.statFile(path: deleted) != nil)
            try await truth.deleteFile(path: deleted)
            try await client.upload(from: local, to: deleted, overwrite: false)
            #expect(try await truth.loadFile(path: deleted) == Self.marker)

            // Found before anything is sent.
            let directory = "\(connections.directory)/directory"
            #expect(try await client.stat(path: directory) == nil)
            try await truth.createDirectory(path: directory)
            await #expect(throws: SMBFileTransferErrors.remotePathIsADirectory(path: directory)) {
                try await client.upload(from: local, to: directory, overwrite: true, atomic: true) { _, _, _, _ in
                    Issue.record("the upload sent data")
                    return true
                }
            }
        }
    }

    @Test("compareFiles ignores stale answers about the sizes of the files")
    func compareFilesWithStaleStats() async throws {
        let configuration = SMBReferenceCache.Configuration(metadata: .answer(for: 60, includingMissing: true))
        try await withCachedConnections(configuration) { connections in
            let (client, truth) = (connections.connection, connections.truth)
            let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: local) }
            let reference = "\(connections.directory)/reference"
            let changing = "\(connections.directory)/changing"

            // Equal when the cache saw them; then one grew, keeping the bytes it had.
            for original in [Data(), Self.payload] {
                try original.write(to: local)
                try await truth.dumpToFile(original, path: reference, flags: [.write, .create, .truncate])

                for remoteOnly in [true, false] {
                    try await truth.dumpToFile(original, path: changing, flags: [.write, .create, .truncate])
                    client.attachCache(SMBReferenceCache(configuration: configuration))
                    #expect(try await client.stat(path: changing)?.size == FileSize(original.count))
                    try await overwriteRemote(truth, changing, at: UInt64(original.count), with: Self.marker)
                    #expect(try await client.stat(path: changing)?.size == FileSize(original.count))

                    let equal = remoteOnly
                        ? try await client.compareFiles(reference, changing)
                        : try await client.compareFiles(local: local, remote: changing)
                    #expect(!equal, "\(original.count) bytes, remote only: \(remoteOnly)")
                }
            }

            // Missing when the cache looked, and equal since.
            let created = "\(connections.directory)/created"
            #expect(try await client.stat(path: created) == nil)
            try await writeRemote(truth, created, Self.payload)
            #expect(try await client.compareFiles(reference, created))
        }
    }

    @Test("answer for a second: once the answer is older, the server is asked again")
    func answerExpires() async throws {
        let configuration = SMBReferenceCache.Configuration(metadata: .answer(for: 1, includingMissing: true))
        try await withCachedConnections(configuration) { connections in
            let path = "\(connections.directory)/file.bin"
            try await writeRemote(connections.truth, path, Self.payload)
            #expect(try await connections.connection.stat(path: path)?.size == 40000)

            try await connections.truth.truncateFile(path: path, toSize: 10)
            try await Task.sleep(for: .milliseconds(1200))
            #expect(try await connections.connection.stat(path: path)?.size == 10)
        }
    }

    @Test("answered stats do not stand in for the stat opening a file makes: a file opened anew shows its version")
    func openingComparesWhatever() async throws {
        let configuration = SMBReferenceCache.Configuration(metadata: .answer(for: 60, includingMissing: true))
        try await withCachedConnections(configuration) { connections in
            let path = "\(connections.directory)/file.bin"
            try await writeRemote(connections.truth, path, Self.payload)
            #expect(try await connections.connection.stat(path: path)?.size == 40000)
            #expect(try await readRemote(connections.connection, path) == Self.payload)

            try await overwriteRemote(connections.truth, path, at: 20000, with: Self.marker)

            // The stat is answered from the cache, but the handle's own stat goes to the server.
            #expect(try await connections.connection.stat(path: path)?.size == 40000)
            #expect(try await readRemote(connections.connection, path) == Self.changed)
        }
    }
}
