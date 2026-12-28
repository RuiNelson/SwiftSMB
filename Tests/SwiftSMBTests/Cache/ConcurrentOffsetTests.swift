@testable import SwiftSMB
import Foundation
import Testing

/// Concurrent calls that use the current offset of one file, with a cache attached.
@Suite(.tags(.integration), .serverConcurrencyLimit)
struct ConcurrentOffsetTests {
    private static let blockLength = 100

    @Test("the cache learns where concurrent writes really went")
    func writes() async throws {
        let connection = try await windowsShareConnection(share: TestShare.private)
        defer { try? await connection.close() }
        let cache = RecordingCache()
        connection.attachCache(cache)
        let path = uniquePath("concurrent-writes")
        defer { try? await connection.delete(path: path) }
        let file = try await connection.openFile([.read, .write, .create, .truncate], path: path)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 1 ... 40 {
                group.addTask { try await file.write(Data(repeating: UInt8(index), count: Self.blockLength)) }
            }
            try await group.waitForAll()
        }
        try await file.close()
        connection.detachCache()

        let contents = try await connection.loadFile(path: path)
        #expect(contents.count == 40 * Self.blockLength)
        var offsets = Set<UInt64>()
        for case let .storeBlock(_, offset, data, .upload) in await cache.events {
            offsets.insert(offset)
            #expect(contents.dropFirst(Int(offset)).prefix(data.count) == data)
        }
        #expect(offsets.count == 40)
    }
}
