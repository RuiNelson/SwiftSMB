import Foundation
import SwiftSMB
import Testing

/// Handles whose bytes are not what the cache knows a path by: named streams, and files that can leave their path while
/// they are open.
@Suite("Cache: handles that go around it", .tags(.integration), .serverConcurrencyLimit)
struct CacheBypassTests {
    /// Runs `body` with a new file that says "contents", read through `cache`.
    private func withFile(
        cache: some SMBBlockLevelReadCache,
        _ body: (_ client: SMBClient, _ path: String) async throws -> Void
    ) async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let path = uniquePath("cache-bypass") + ".txt"
        try await client.dumpToFile(Data("contents".utf8), path: path)
        defer { try? await client.deleteFile(path: path) }
        let note = try await client.openFile([.write, .create], path: path, stream: "note")
        try await note.write(Data("a note".utf8))
        try await note.close()
        client.attachCache(cache)
        try await body(client, path)
    }

    /// Ways of opening a file that the cache has no say in.
    enum Handle: CaseIterable {
        case stream
        case sharedForDeletion

        func open(_ flags: SMBFile.OpenFlags, path: String, client: SMBClient) async throws -> SMBFile {
            switch self {
            case .stream: try await client.openFile(flags, path: path, stream: "note")
            case .sharedForDeletion: try await client.openFile(flags, path: path, sharing: [.read, .write, .delete])
            }
        }
    }

    @Test("reading through such a handle neither asks the cache nor hands it anything", arguments: Handle.allCases)
    func reads(handle: Handle) async throws {
        let cache = RecordingCache()
        try await withFile(cache: cache) { client, path in
            await cache.reset()
            let file = try await handle.open(.read, path: path, client: client)
            _ = try await file.readAll()
            _ = try await file.pread(upTo: 3, at: 1)
            _ = try await file.stat
            try await file.close()
            #expect(await cache.events == [])
            #expect(await cache.requestCalls == [])
        }
    }

    @Test("a change through such a handle only invalidates the file", arguments: Handle.allCases)
    func changes(handle: Handle) async throws {
        let cache = RecordingCache()
        try await withFile(cache: cache) { client, path in
            await cache.reset()
            let file = try await handle.open([.read, .write], path: path, client: client)
            try await file.write(Data("changed".utf8))
            try await file.pwrite(Data("changed".utf8), at: 3)
            try await file.truncate(toSize: 2)
            try await file.close()
            let events = await cache.events
            #expect(events.count == 4)
            #expect(events.allSatisfy { $0 == .invalidate(path: path) })
        }
    }

    @Test("the contents of a file and its stream never mix in the cache")
    func contentsAndStream() async throws {
        try await withFile(cache: SMBReferenceCache(configuration: .init())) { client, path in
            for _ in 0 ..< 2 {
                #expect(try await client.loadFile(path: path) == Data("contents".utf8))
                let note = try await client.openFile([.read, .write], path: path, stream: "note")
                #expect(try await note.readAll() == Data("a note".utf8))
                try await note.pwrite(Data("a note".utf8), at: 0)
                #expect(try await client.loadFile(path: path) == Data("contents".utf8))
                #expect(try await note.pread(upTo: 100, at: 0) == Data("a note".utf8))
                try await note.close()
            }
        }
    }

    @Test("a file replaced while it is open leaves nothing of itself in the cache")
    func replacedWhileOpen() async throws {
        try await withFile(cache: SMBReferenceCache(configuration: .init())) { client, path in
            let other = try await windowsShareConnection()
            defer { try? await other.close() }
            let file = try await client.openFile(.read, path: path, sharing: [.read, .write, .delete])
            // Another client moves the file away and puts a new one in its place.
            try await other.rename(from: path, to: path + ".old")
            defer { try? await other.deleteFile(path: path + ".old") }
            try await other.dumpToFile(Data("NEW FILE".utf8), path: path)
            #expect(try await client.loadFile(path: path) == Data("NEW FILE".utf8))
            #expect(try await file.readAll() == Data("contents".utf8))
            try await file.close()
            #expect(try await client.loadFile(path: path) == Data("NEW FILE".utf8))
        }
    }
}
