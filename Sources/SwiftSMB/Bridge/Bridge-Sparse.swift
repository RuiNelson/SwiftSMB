import Foundation

// Sparse files: files whose long runs of zeros take no space on the server.

extension Bridge {
    /// Marks an open file as sparse, or as not sparse.
    static func setSparse(context: Context, file: FileHandle, _ isSparse: Bool) async throws {
        try await perform(context: context) {
            let compound = try Compound(context: context, operation: "setSparse", file: file)
            _ = try compound.control(.setSparse, input: Data([isSparse ? 1 : 0])) { _ in }
            try compound.run()
        }
    }

    /// Fills a range of an open file with zeros.
    static func zero(context: Context, file: FileHandle, range: Range<FileOffset>) async throws {
        var input = Data()
        input.appendLittleEndian(range.lowerBound)
        input.appendLittleEndian(range.upperBound)
        try await perform(context: context) { [input] in
            let compound = try Compound(context: context, operation: "zero", file: file)
            _ = try compound.control(.setZeroData, input: input) { _ in }
            try compound.run()
        }
    }

    /// The bytes that describe a range (`FILE_ALLOCATED_RANGE_BUFFER`, MS-FSCC 2.3.49): its offset and its length.
    private static let allocatedRangeLength = 16

    /// Returns the parts of `range` that take space in an open file, in ascending order.
    ///
    /// - Parameter maximumCount: The most ranges to ask for at a time.
    static func allocatedRanges(
        context: Context,
        file: FileHandle,
        in range: Range<FileOffset>,
        maximumCount: Int = 4096
    ) async throws -> [Range<FileOffset>] {
        // The server counts with signed integers.
        let end = min(range.upperBound, FileOffset(Int64.max))
        var start = range.lowerBound
        var ranges: [Range<FileOffset>] = []
        while start < end {
            let remaining = start ..< end
            let (found, isPartial) = try await ask(context: context, requestCount: 1) { context in
                var input = Data()
                input.appendLittleEndian(remaining.lowerBound)
                input.appendLittleEndian(remaining.upperBound - remaining.lowerBound)
                let compound = try Compound(context: context, operation: "allocatedRanges", file: file)
                let answer = try compound.control(
                    .queryAllocatedRanges,
                    input: input,
                    maximumLength: maximumCount * allocatedRangeLength,
                    acceptsPartialReply: true
                ) { try (decodeAllocatedRanges($0, in: remaining), $0.isPartial) }
                return (compound, answer.get)
            }
            ranges += found
            // When not everything fits, the rest is after the last range that did.
            guard isPartial, let last = found.last else { break }
            start = last.upperBound
        }
        return ranges
    }

    /// Decodes the ranges of a reply, cut to `limits`.
    static func decodeAllocatedRanges(
        _ reply: ReplyReader,
        in limits: Range<FileOffset>
    ) throws -> [Range<FileOffset>] {
        var ranges: [Range<FileOffset>] = []
        for offset in stride(from: 0, to: reply.count, by: allocatedRangeLength) {
            let start = try reply.integer(at: offset, as: FileOffset.self)
            let (end, overflow) = try start.addingReportingOverflow(reply.integer(at: offset + 8))
            guard !overflow, start >= ranges.last?.upperBound ?? 0 else {
                throw reply.malformed("Server returned allocated ranges out of order")
            }
            let range = (start ..< end).clamped(to: limits)
            if !range.isEmpty {
                ranges.append(range)
            }
        }
        return ranges
    }
}
