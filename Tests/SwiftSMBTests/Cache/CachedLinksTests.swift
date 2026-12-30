@testable import SwiftSMB
import Foundation
import Testing

/// ``SMBReferenceCache`` on links that the server leaves to the client, as a Windows server does.
@Suite("ReferenceCache: links left to the client", .tags(.integration), .serverConcurrencyLimit)
struct CachedLinksTests {
    private static let link = "file-link"
    private static let contents = Data("linked".utf8)

    /// Reads the link through a cache of `configuration`, and hands `body` the file, which is still open.
    private func withCachedLink(
        _ configuration: SMBReferenceCache.Configuration,
        _ body: (SMBClient, GatedCache, SMBFile) async throws -> Void
    ) async throws {
        let client = try await windowsShareConnection(share: TestShare.links)
        defer { try? await client.close() }
        let control = try await client.fork()
        defer { try? await control.close() }
        let cache = GatedCache(SMBReferenceCache(controlConnection: control, configuration: configuration))
        client.attachCache(cache)

        let file = try await client.openFile([.read], path: Self.link)
        defer { try? await file.close() }
        #expect(try await file.pread(upTo: 100, at: 0) == Self.contents)
        #expect(await cache.inner.cachedRanges(path: Self.link) == [0 ..< 6])
        try await body(client, cache, file)
    }

    @Test("a check compares the file a link leads to", arguments: [
        SMBReferenceCache.TrustPolicy.statOnServer,
        .sampleBlocks(count: 2),
    ])
    func check(policy: SMBReferenceCache.TrustPolicy) async throws {
        try await withCachedLink(.init(trustPolicy: policy, revalidationInterval: 0)) { _, cache, file in
            for _ in 0 ..< 3 {
                let hits = cache.hits
                let data = try await file.pread(upTo: 6, at: 0)
                #expect(data == Self.contents)
                #expect(cache.hits == hits + 1)
            }
        }
    }

    @Test("a stat of a link leaves what was read through it, and opening it again too")
    func stat() async throws {
        try await withCachedLink(.init()) { client, cache, file in
            for _ in 0 ..< 2 {
                let stat = try await client.stat(path: Self.link)
                #expect(stat?.type == .link)
                let hits = cache.hits
                #expect(try await file.pread(upTo: 6, at: 0) == Self.contents)
                #expect(try await client.loadFile(path: Self.link) == Self.contents)
                #expect(cache.hits > hits + 1)
            }
        }
    }

    @Test("a listing and a stat show the same inode for a file, so neither drops its blocks")
    func inodes() async throws {
        let client = try await windowsShareConnection(share: TestShare.links)
        defer { try? await client.close() }
        let listed = try #require(try await client.listDirectory(path: "").first { $0.name == "top.txt" })
        let stat = try #require(try await client.stat(path: "top.txt"))
        #expect(stat.inode != 0)
        #expect(listed.stat.inode == stat.inode)
    }
}
