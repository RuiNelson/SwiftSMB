@testable import SwiftSMB
import Foundation
import Testing

@Suite("Cache: identifiers")
struct CacheIdentifierTests {
    @Test("request identifiers never repeat, even when made concurrently")
    func requestIDsAreUnique() async {
        let ids = await withTaskGroup(of: [SMBCache.RequestID].self) { group in
            for _ in 0 ..< 8 {
                group.addTask {
                    (0 ..< 1000).map { _ in SMBCache.RequestID() }
                }
            }
            return await group.reduce(into: []) { $0 += $1 }
        }
        #expect(ids.count == 8000)
        #expect(Set(ids).count == ids.count)
    }

    @Test("file identifiers never repeat, even when made concurrently")
    func fileIDsAreUnique() async {
        let ids = await withTaskGroup(of: [SMBCache.FileID].self) { group in
            for _ in 0 ..< 8 {
                group.addTask {
                    (0 ..< 1000).map { _ in SMBCache.FileID() }
                }
            }
            return await group.reduce(into: []) { $0 += $1 }
        }
        #expect(ids.count == 8000)
        #expect(Set(ids).count == ids.count)
    }

    @Test("an identifier equals only itself")
    func identifierEquality() {
        let request = SMBCache.RequestID()
        let copy = request
        #expect(request == copy)
        #expect(request != SMBCache.RequestID())

        let file = SMBCache.FileID()
        #expect(file == file)
        #expect(file != SMBCache.FileID())
    }

    @Test("the counter hands out increasing values")
    func counterIncreases() {
        let counter = ProcessUniqueCounter(label: "test")
        #expect(counter.next() == 1)
        #expect(counter.next() == 2)
        #expect(counter.next() == 3)
    }

    @Test("a file identifier describes itself")
    func fileIDDescription() {
        #expect(SMBCache.FileID().description.hasPrefix("CacheFileID("))
    }
}

@Suite("Cache: ReferenceCache configuration")
struct ReferenceCacheConfigurationTests {
    @Test("defaults trust reports, keep uploads, and match paths exactly")
    func defaults() {
        let configuration = SMBReferenceCache.Configuration()
        #expect(configuration.keepsUploads)
        #expect(configuration.trustPolicy == .trustReports)
        #expect(configuration.revalidationInterval == 30)
        #expect(configuration.metadata == .neverAnswer)
        #expect(configuration.pathMatching == .exact)
        #expect(!configuration.needsControlConnection)
    }

    @Test("checks against the server need a control connection")
    func controlConnection() {
        #expect(SMBReferenceCache.Configuration(trustPolicy: .statOnServer).needsControlConnection)
        #expect(SMBReferenceCache.Configuration(trustPolicy: .sampleBlocks(count: 4)).needsControlConnection)
        #expect(
            !SMBReferenceCache.Configuration(
                metadata: .answer(for: 5, includingMissing: true),
                pathMatching: .caseInsensitive
            ).needsControlConnection
        )
    }

    @Test("sampling scans by bisection unless told otherwise")
    func sampleBlocksDefaultScan() {
        #expect(
            SMBReferenceCache.TrustPolicy.sampleBlocks(count: 2)
                == .sampleBlocks(count: 2, scan: .bisection)
        )
        #expect(
            SMBReferenceCache.TrustPolicy.sampleBlocks(count: 2, scan: .startToEnd)
                != .sampleBlocks(count: 2, scan: .bisection)
        )
    }

    @Test("valid configurations pass validation")
    func validation() {
        SMBReferenceCache.Configuration(
            trustPolicy: .sampleBlocks(count: 1, scan: .endToStart),
            revalidationInterval: 0,
            metadata: .answer(for: 0, includingMissing: false)
        ).validate()
        SMBReferenceCache.Configuration(revalidationInterval: nil).validate()
    }
}

@Suite("Cache: attaching to a connection")
struct ConnectionCacheAttachmentTests {
    /// A connection around a context that never connected, which is all attaching needs.
    private func makeConnection() throws -> SMBClient {
        try SMBClient(
            server: SMBLocation(host: "localhost"),
            share: "share",
            configuration: SMBConfiguration(),
            credentials: nil,
            context: Bridge.createContext(),
            negotiatedDialect: .smb3_11,
            serverGUID: UUID(),
            sessionID: 1,
            maxReadSize: 65536,
            maxWriteSize: 65536
        )
    }

    @Test("attach, replace, and detach")
    func attachAndDetach() async throws {
        let connection = try makeConnection()
        #expect(!connection.hasCacheAttached())

        let first = RecordingCache()
        connection.attachCache(first)
        #expect(connection.hasCacheAttached())
        #expect(connection.cache as? RecordingCache === first)

        let second = RecordingCache()
        connection.attachCache(second)
        #expect(connection.cache as? RecordingCache === second)

        connection.detachCache()
        #expect(!connection.hasCacheAttached())
        #expect(connection.cache == nil)

        connection.detachCache()
        #expect(!connection.hasCacheAttached())

        try? await connection.close()
    }

    @Test("disconnecting detaches the cache, and a disconnected connection takes none")
    func disconnectDetaches() async throws {
        let connection = try makeConnection()
        connection.attachCache(RecordingCache())
        #expect(connection.hasCacheAttached())

        try? await connection.close()
        #expect(!connection.hasCacheAttached())

        connection.attachCache(RecordingCache())
        #expect(!connection.hasCacheAttached())
    }

    @Test("graceful disconnection detaches the cache")
    func gracefulDisconnectDetaches() async throws {
        let connection = try makeConnection()
        connection.attachCache(RecordingCache())

        try? await connection.closeGracefully()
        #expect(!connection.hasCacheAttached())
    }

    @Test("every attachment is a new one, even of the same cache")
    func attachmentsAreDistinct() async throws {
        let connection = try makeConnection()
        let cache = RecordingCache()

        connection.attachCache(cache)
        let first = try #require(connection.cacheAttachment)
        connection.attachCache(cache)
        let second = try #require(connection.cacheAttachment)
        #expect(first.cache as? RecordingCache === second.cache as? RecordingCache)

        try? await connection.close()
    }
}

/// A cache that answers nothing and records what it was told, to check that the protocol can be adopted.
private actor RecordingCache: SMBBlockLevelReadCache {
    private(set) var calls: [String] = []

    func storeBlock(
        _ data: Data,
        path: String,
        offset: UInt64,
        source: SMBCache.BlockSource,
        request: SMBCache.RequestID?
    ) {
        calls.append("storeBlock(\(path), \(offset), \(data.count))")
    }

    func retrieveBlock(path: String, offset: FileOffset, upTo: FileSize, request: SMBCache.RequestID) -> Data? {
        calls.append("retrieveBlock(\(path), \(offset), \(upTo))")
        return nil
    }

    func storeStat(_ result: SMBStat?, path: String, request: SMBCache.RequestID) {
        calls.append("storeStat(\(path))")
    }

    func storeLinkTargetStat(_ target: SMBStat, path: String, request: SMBCache.RequestID) {
        calls.append("storeLinkTargetStat(\(path))")
    }

    func storeDirectoryListing(_ entries: [SMBDirectory.Entry], path: String, request: SMBCache.RequestID) {
        calls.append("storeDirectoryListing(\(path), \(entries.count))")
    }

    func retrieveStat(path: String, request: SMBCache.RequestID) -> SMBCache.CachedStat? {
        calls.append("retrieveStat(\(path))")
        return nil
    }

    func retrieveDirectoryListing(path: String, request: SMBCache.RequestID) -> [SMBDirectory.Entry]? {
        calls.append("retrieveDirectoryListing(\(path))")
        return nil
    }

    func beginRequest(_ request: SMBCache.RequestID) {
        calls.append("beginRequest")
    }

    func requestEnded(_ request: SMBCache.RequestID) {
        calls.append("requestEnded")
    }

    func didRename(from: String, to: String) {
        calls.append("didRename(\(from), \(to))")
    }

    func didAppend(path: String, byteCount: UInt64) {
        calls.append("didAppend(\(path), \(byteCount))")
    }

    func invalidate(path: String) {
        calls.append("invalidate(\(path))")
    }
}
