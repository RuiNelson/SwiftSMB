@testable import SwiftSMB
import Foundation
import Testing

@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBSparseFileTests {
    /// A power of two that every file system can tell apart.
    private static let block: FileOffset = 65536

    /// Runs `body` with a new file of eight blocks without zeros, open for reading and writing.
    private func withFile(
        cache: any SMBBlockLevelReadCache? = nil,
        _ body: (_ client: SMBClient, _ file: SMBFile) async throws -> Void
    ) async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        if let cache {
            client.attachCache(cache)
        }
        let path = uniquePath("sparse") + ".bin"
        let file = try await client.openFile([.read, .write, .create], path: path)
        defer { try? await client.deleteFile(path: path) }
        try await file.write(Data(repeating: 1, count: Int(Self.block) * 8))
        try await body(client, file)
        try await file.close()
    }

    @Test("a file is sparse only while it says so")
    func setSparse() async throws {
        try await withFile { client, file in
            #expect(try await client.filesystemStat().flags.contains(.sparseFiles))
            #expect(try await !file.stat.attributes.contains(.sparseFile))
            try await file.setSparse(true)
            #expect(try await file.stat.attributes.contains(.sparseFile))
            try await file.setSparse(false)
            #expect(try await !file.stat.attributes.contains(.sparseFile))
        }
    }

    @Test("cleared parts of a sparse file read as zeros and take no space")
    func holes() async throws {
        try await withFile { _, file in
            #expect(try await file.allocatedRanges() == [0 ..< Self.block * 8])
            try await file.setSparse(true)
            try await file.zero(Self.block ..< Self.block * 3)
            try await file.zero(Self.block * 5 ..< Self.block * 6)

            #expect(try await file.stat.size == Self.block * 8)
            #expect(try await file.pread(upTo: Self.block * 2, at: Self.block)
                == Data(count: Int(Self.block) * 2))
            #expect(try await file.pread(upTo: 1, at: Self.block * 3) == Data([1]))
            #expect(try await file.allocatedRanges() == [
                0 ..< Self.block,
                Self.block * 3 ..< Self.block * 5,
                Self.block * 6 ..< Self.block * 8,
            ])
            #expect(try await file.allocatedRanges(in: Self.block * 2 ..< Self.block * 4) == [
                Self.block * 3 ..< Self.block * 4,
            ])
            #expect(try await file.allocatedRanges(in: Self.block ..< Self.block * 3).isEmpty)
            #expect(try await file.allocatedRanges(in: Self.block * 100 ..< Self.block * 200).isEmpty)
            #expect(try await file.allocatedRanges(in: 5 ..< 5).isEmpty)
        }
    }

    @Test("clearing a range changes no other byte, nor the size of the file")
    func zeroUnaligned() async throws {
        try await withFile { _, file in
            try await file.zero(100 ..< 200)
            try await file.zero(300 ..< 300)
            try await file.zero(Self.block * 8 - 10 ..< Self.block * 8 + 10)
            #expect(try await file.stat.size == Self.block * 8)
            var expected = Data(repeating: 1, count: Int(Self.block) * 8)
            expected.replaceSubrange(100 ..< 200, with: Data(count: 100))
            expected.replaceSubrange(expected.count - 10 ..< expected.count, with: Data(count: 10))
            #expect(try await file.pread(upTo: .max, at: 0) == expected)
        }
    }

    @Test("ranges that do not fit one reply are asked for again")
    func manyRanges() async throws {
        try await withFile { client, file in
            try await file.setSparse(true)
            for block in stride(from: FileOffset(1), to: 8, by: 2) {
                try await file.zero(block * Self.block ..< (block + 1) * Self.block)
            }
            let expected = stride(from: FileOffset(0), to: 8, by: 2).map {
                $0 * Self.block ..< ($0 + 1) * Self.block
            }
            for maximumCount in [1, 2, 3, 4, 100] {
                let ranges = try await Bridge.allocatedRanges(
                    context: client.requireContext(),
                    file: file.requireHandle(),
                    in: 0 ..< .max,
                    maximumCount: maximumCount
                )
                #expect(ranges == expected)
            }
        }
    }

    @Test("the cache forgets a file that is cleared")
    func cache() async throws {
        let cache = RecordingCache()
        try await withFile(cache: cache) { client, file in
            await cache.reset()
            try await file.setSparse(true)
            try await file.zero(0 ..< 10)
            #expect(await cache.events == [.invalidate(path: file.path), .invalidate(path: file.path)])
            #expect(try await file.pread(upTo: 11, at: 0) == Data(count: 10) + [1])
            client.detachCache()
        }
    }

    @Test("a file open only for reading cannot be cleared, and the connection stays usable")
    func readOnlyHandle() async throws {
        try await withFile { client, file in
            let reader = try await client.openFile(.read, path: file.path)
            let zero = await #expect(throws: SMBError.self) { try await reader.zero(0 ..< 10) }
            #expect(zero?.ntStatus == .accessDenied)
            #expect(try await reader.allocatedRanges() == [0 ..< Self.block * 8])
            try await reader.close()
        }
    }
}
