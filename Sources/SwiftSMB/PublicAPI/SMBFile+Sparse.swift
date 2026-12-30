import Foundation

public extension SMBFile {
    /// Marks the file as sparse, or as not sparse.
    ///
    /// The server keeps no space for the parts of a sparse file that were never written, or that ``zero(_:)`` cleared.
    /// They read as zeros. A file that is sparse has the attribute ``SMBStat/Attributes/sparseFile``.
    ///
    /// The file must be open for writing, on a file system with ``SMBFilesystemStat/Flags/sparseFiles``.
    ///
    /// - Parameter isSparse: Whether the file is to be sparse.
    /// - Throws: ``SMBMisuseError`` or ``SMBError``.
    func setSparse(_ isSparse: Bool) async throws {
        try await changingContents(operation: "SMBFile.setSparse") { context, handle in
            try await Bridge.setSparse(context: context, file: handle, isSparse)
        }
    }

    /// Fills a range of the file with zeros, without sending them.
    ///
    /// In a sparse file the range stops taking space on the server; see ``setSparse(_:)``. The size of the file stays
    /// the same, also when the range goes past its end.
    ///
    /// The file must be open for writing.
    ///
    /// - Parameter range: The bytes to clear.
    /// - Throws: ``SMBMisuseError`` or ``SMBError``.
    func zero(_ range: Range<FileOffset>) async throws {
        try await changingContents(operation: "SMBFile.zero") { context, handle in
            try await Bridge.zero(context: context, file: handle, range: range)
        }
    }

    /// Returns the parts of the file that take space on the server. The others read as zeros.
    ///
    /// A copy of a sparse file only has to read and write these. The server decides how finely it tells the parts
    /// apart, so a range can have zeros in it, and all of a file that isn't sparse is one range.
    ///
    /// The file must be open for reading.
    ///
    /// - Parameter range: The part of the file to look at, or `nil` for all of it.
    /// - Returns: The ranges, in ascending order, within `range` and within the file.
    /// - Throws: ``SMBMisuseError`` or ``SMBError``.
    func allocatedRanges(in range: Range<FileOffset>? = nil) async throws -> [Range<FileOffset>] {
        try await connection.withOperation {
            let context = try connection.requireContext()
            let handle = try requireHandle()
            return try await Bridge.allocatedRanges(context: context, file: handle, in: range ?? 0 ..< .max)
        }
    }
}
