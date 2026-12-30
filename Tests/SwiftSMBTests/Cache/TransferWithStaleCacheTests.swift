@testable import SwiftSMB
import Foundation
import Testing

/// Transfers of files that another client changed, with a cache that still answers for them as they were.
@Suite(.tags(.integration), .serverConcurrencyLimit)
struct TransferWithStaleCacheTests {
    /// Runs `body` with a client whose cache takes the file at the path for one of `cachedSize` bytes, or for missing,
    /// while the server has the first `size` bytes of `data`.
    private func withStaleStat(
        cachedSize: Int?,
        data: Data,
        size: Int,
        _ body: (SMBClient, String, URL) async throws -> Void
    ) async throws {
        let client = try await windowsShareConnection(share: TestShare.private)
        defer { try? await client.close() }
        let other = try await windowsShareConnection(share: TestShare.private)
        defer { try? await other.close() }
        let path = uniquePath("stale")
        defer { try? await other.delete(path: path) }
        let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: local) }

        if let cachedSize {
            try await other.dumpToFile(data.prefix(cachedSize), path: path)
        }
        client.attachCache(SMBReferenceCache(configuration: .init(metadata: .answer(for: 600, includingMissing: true))))
        _ = try await client.stat(path: path)
        try await other.dumpToFile(data.prefix(size), path: path)
        #expect(try await client.stat(path: path)?.size == cachedSize.map(FileSize.init))
        try await body(client, path, local)
    }

    private let data = Data((0 ..< 10000).map { UInt8(truncatingIfNeeded: $0 / 7) })

    @Test("an upload resumes from the size the server has", arguments: [nil, 100] as [Int?], [false, true])
    func resumedUpload(cachedSize: Int?, atomic: Bool) async throws {
        try await withStaleStat(cachedSize: cachedSize, data: data, size: 4000) { client, path, local in
            try data.write(to: local)
            try await client.upload(from: local, to: path, resume: true, atomic: atomic)
            client.detachCache()
            #expect(try await client.loadFile(path: path) == data)
        }
    }

    @Test("a stream upload in place tells the cache of the bytes it drops", arguments: [0, 500])
    func resumedStreamUpload(tailSize: Int) async throws {
        try await withCacheTestDirectory { client, directory in
            let path = directory + "/file.bin"
            try await makeRemoteFile(client, path: path, contents: data)
            client.attachCache(SMBReferenceCache(configuration: .init(metadata: .answer(
                for: 600,
                includingMissing: false
            ))))
            #expect(try await client.loadFile(path: path) == data)
            #expect(try await client.stat(path: path)?.size == FileSize(data.count))

            let tail = Data(repeating: 0xEE, count: tailSize)
            try await client.upload(
                from: InputStream(data: tail),
                to: path,
                startFromFileOffset: 4000,
                atomic: false
            ) { _, _, _, _ in true }
            #expect(try await client.stat(path: path)?.size == FileSize(4000 + tailSize))
            #expect(try await client.loadFile(path: path) == data.prefix(4000) + tail)
        }
    }

    @Test("a stream upload in place truncates only a file that is longer than its offset", arguments: [4000, 4001])
    func truncatesOnlyLongerFiles(size: Int) async throws {
        try await withCacheTestDirectory { client, directory in
            let path = directory + "/file.bin"
            try await makeRemoteFile(client, path: path, contents: data.prefix(size))
            let cache = RecordingCache()
            client.attachCache(cache)
            // Without bytes to write, only a truncation changes the file.
            try await client.upload(
                from: InputStream(data: Data()),
                to: path,
                startFromFileOffset: 4000,
                atomic: false
            ) { _, _, _, _ in true }
            #expect(await cache.events.contains(.invalidate(path: path)) == (size > 4000))
        }
    }

    @Test("a download gets all of the file", arguments: [nil, 100] as [Int?])
    func download(cachedSize: Int?) async throws {
        try await withStaleStat(cachedSize: cachedSize, data: data, size: 4000) { client, path, local in
            try await client.download(from: path, to: local)
            #expect(try Data(contentsOf: local) == data.prefix(4000))
        }
    }
}
