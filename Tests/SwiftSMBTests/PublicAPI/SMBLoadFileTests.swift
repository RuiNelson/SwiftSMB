@testable import SwiftSMB
import Foundation
import Testing

@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBLoadFileTests {
    private static let blockSize = 65536

    /// Bytes whose value tells where they are.
    private static func contents(count: Int) -> Data {
        Data((0 ..< count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8 &+ $0 >> 16) })
    }

    @Test("a file is loaded whole, whatever its size and the connection", arguments: [
        SMBConfiguration(dialect: .exact(.smb2_02)),
        SMBConfiguration(dialect: .exact(.smb2_10)),
        SMBConfiguration(dialect: .exact(.smb3_11), signing: .required),
        SMBConfiguration(dialect: .exact(.smb3_11), encryption: .required),
    ])
    func sizes(configuration: SMBConfiguration) async throws {
        let client = try await SMBClient(
            SMBLocation(host: testServerHost),
            share: TestShare.private,
            credentials: SMBCredentials(user: TestCredentials.user, password: TestCredentials.password),
            configuration: configuration
        )
        defer { try? await client.close() }
        let path = uniquePath("load")
        defer { try? await client.deleteFile(path: path) }
        let block = Self.blockSize
        // Around one block, a few blocks, and more than are read without opening the file for good.
        for count in [0, 1, 13, block - 1, block, block + 1, block * 5 + 7, block * 33, block * 33 + 1] {
            let contents = Self.contents(count: count)
            try await client.dumpToFile(contents, path: path)
            #expect(try await client.loadFile(path: path, blockSize: FileSize(block)) == contents)
        }
        #expect(try await client.loadFile(path: path) == Self.contents(count: block * 33 + 1))
    }

    @Test("files loaded together do not mix")
    func concurrentLoads() async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let root = uniquePath("load-many")
        try await client.createDirectory(path: root)
        defer { try? await client.delete(path: root) }
        for index in 0 ..< 24 {
            try await client.dumpToFile(Self.contents(count: index * 20000), path: "\(root)/\(index)")
        }
        let loaded = try await withThrowingTaskGroup(of: (Int, Data).self) { group in
            for index in 0 ..< 24 {
                group.addTask {
                    try await (index, client.loadFile(path: "\(root)/\(index)", blockSize: FileSize(Self.blockSize)))
                }
            }
            return try await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
        for index in 0 ..< 24 {
            #expect(loaded[index] == Self.contents(count: index * 20000))
        }
    }

    /// Loads a file of `count` bytes, and checks that nothing has it open the moment the call returns: another
    /// connection opens it for itself, and deletes it.
    @Test("nothing is left open when a load returns", arguments: [0, 13, 65536 * 4, 65536 * 40])
    func leavesNothingOpen(count: Int) async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let other = try await client.fork()
        defer { try? await other.close() }
        for _ in 0 ..< 5 {
            let path = uniquePath("load-closed")
            try await client.dumpToFile(Self.contents(count: count), path: path)
            #expect(try await client.loadFile(path: path, blockSize: 65536).count == count)
            try await other.openFile(.read, path: path, sharing: []).close()
            _ = try await client.loadFile(path: path, blockSize: 65536)
            try await other.deleteFile(path: path)
            #expect(try await other.stat(path: path) == nil)
        }
    }

    @Test("a load that is cancelled throws, and leaves the file closed")
    func cancellation() async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let path = uniquePath("load-cancelled")
        try await client.dumpToFile(Self.contents(count: 65536 * 20), path: path)
        defer { try? await client.deleteFile(path: path) }
        for delay in [0, 200, 1000, 3000] as [UInt64] {
            let load = Task { try await client.loadFile(path: path, blockSize: 65536) }
            try await Task.sleep(nanoseconds: delay * 1000)
            load.cancel()
            // It may have finished first.
            if case let .failure(error) = await load.result {
                #expect(error is CancellationError)
            }
            try await client.openFile(.read, path: path, sharing: []).close()
        }
    }

    @Test("a file that changes while it is loaded is never put together from two versions")
    func changingFile() async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let writer = try await client.fork()
        defer { try? await writer.close() }
        let path = uniquePath("load-changing")
        // Every version is all of one byte, and replaces the one before it in one step.
        let count = Self.blockSize * 6
        let lastVersion: UInt8 = 40
        try await writer.dumpToFile(Data(repeating: 0, count: count), path: path)
        defer { try? await client.deleteFile(path: path) }
        let isDone = Protected(false, label: "test")
        async let versions: Void = {
            defer { isDone.current = true }
            for version in 1 ... lastVersion {
                try await writer.dumpToFile(Data(repeating: version, count: count), path: path + ".new")
                // The server refuses to replace the file while the other connection reads it.
                while await (try? writer.rename(from: path + ".new", to: path, overwrite: true)) == nil {
                    await Task.yield()
                }
            }
        }()
        var loads = 0
        var misses = 0
        while !isDone.current {
            do {
                let data = try await client.loadFile(path: path, blockSize: FileSize(Self.blockSize))
                #expect(data.count == count)
                #expect(Set(data).count == 1)
                loads += 1
            }
            catch let error as SMBError where error.ntStatus == .sharingViolation {
                // A file that keeps changing is opened in the end, which can meet a rename under way.
            }
            catch let error as SMBError where error.ntStatus == .objectNameNotFound {
                // Samba opens the file, and then looks at how many names it has. If a rename replaced it in between,
                // that is none, and Samba answers that there is no such file. A few runs in 100 see it once, so more
                // than two have another cause.
                misses += 1
                try #require(misses <= 2, "missing \(misses) times in \(loads + misses) loads")
            }
        }
        try await versions
        #expect(loads > 0)
        // Nothing replaces the file any more, so nothing excuses an error.
        let last = try await client.loadFile(path: path, blockSize: FileSize(Self.blockSize))
        #expect(last == Data(repeating: lastVersion, count: count))
    }

    @Test("a file that cannot be loaded says why", arguments: [
        ("missing.txt", SMBStatus.objectNameNotFound),
        ("Reports", .fileIsADirectory),
    ])
    func errors(path: String, status: SMBStatus) async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let error = await #expect(throws: SMBError.self) { try await client.loadFile(path: path) }
        #expect(error?.ntStatus == status)
        #expect(try await client.loadFile(path: "report.txt") == Data("as of now".utf8))
    }

    @Test("a cache still learns which version of the file it is given")
    func withCache() async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let cache = RecordingCache()
        client.attachCache(cache)
        #expect(try await client.loadFile(path: "report.txt") == Data("as of now".utf8))
        let events = await cache.events
        #expect(events.contains(.storeStat(path: "report.txt", size: 9)))
        #expect(events.contains { $0.isBlockEvent })
    }
}
