@testable import SwiftSMB
import Foundation
import Testing

/// The allocated ranges of a file as they travel (MS-FSCC 2.3.50).
struct AllocatedRangesTests {
    private static func decode(
        _ ranges: [(offset: UInt64, length: UInt64)],
        in limits: Range<FileOffset> = 0 ..< .max,
        dropping: Int = 0
    ) throws -> [Range<FileOffset>] {
        var data = Data()
        for range in ranges {
            data.appendLittleEndian(range.offset)
            data.appendLittleEndian(range.length)
        }
        return try data.dropLast(dropping).withUnsafeBytes { buffer in
            try Bridge.decodeAllocatedRanges(Bridge.ReplyReader(buffer, operation: "test"), in: limits)
        }
    }

    @Test("each range has an offset and a length") func decoding() throws {
        #expect(try Self.decode([]).isEmpty)
        #expect(try Self.decode([(0, 4096), (65536, 10), (1 << 40, 1 << 30)]) == [
            0 ..< 4096,
            65536 ..< 65546,
            1 << 40 ..< (1 << 40) + (1 << 30),
        ])
    }

    @Test("ranges are cut to what was asked for") func limits() throws {
        #expect(try Self.decode([(0, 100), (200, 100), (300, 0), (400, 100)], in: 50 ..< 450) == [
            50 ..< 100,
            200 ..< 300,
            400 ..< 450,
        ])
        #expect(try Self.decode([(0, 100), (500, 100)], in: 150 ..< 450).isEmpty)
    }

    @Test("a reply that does not hold together is an error") func malformed() {
        for body in [
            { () throws in try Self.decode([(0, 100)], dropping: 1) },
            { () throws in try Self.decode([(1, .max)]) },
            { () throws in try Self.decode([(100, 100), (0, 100)]) },
            { () throws in try Self.decode([(0, 100), (99, 100)]) },
        ] {
            let error = #expect(throws: SMBError.self) { try body() }
            #expect(error?.ntStatus == .invalidNetworkResponse)
        }
    }
}
