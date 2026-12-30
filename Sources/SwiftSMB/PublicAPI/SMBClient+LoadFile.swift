import Foundation

public extension SMBClient {
    /// Reads an entire file into memory.
    ///
    /// A file that fits one block takes one round trip to the server, unless a cache is attached.
    ///
    /// - Parameters:
    ///   - path: The path to the file, relative to the share root.
    ///   - blockSize: The preferred read block size. Values above the server maximum are clamped automatically. Zero
    /// stops the process.
    /// - Returns: The file contents (empty `Data` for an empty file).
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing``, ``SMBError``, or `CancellationError`.
    func loadFile(path: String, blockSize: FileSize? = nil) async throws -> Data {
        if let blockSize {
            precondition(blockSize > 0, "blockSize must be greater than zero")
        }
        return try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.loadFile")
            // The cache wants to know which version of the file is open.
            if cache == nil, let data = try await loadInParts(path: path, blockSize: clampedReadBlockSize(blockSize)) {
                return data
            }
            let file = try await openFile([.read], path: path)
            defer { try? await file.close() }
            return try await file.readAll(blockSize: blockSize) ?? Data()
        }
    }
}

private extension SMBClient {
    /// The most blocks to read each with an open of its own. In a longer file, the round trips that opening and closing
    /// it take no longer matter.
    static let maximumPartCount: FileSize = 32

    /// The file changed between two of its parts, or the server does not read this way.
    struct PartsDoNotFit: Error {
    }

    /// Reads a file in blocks that each open and close it, so that none of them waits for that, and nothing is left
    /// open when this returns.
    ///
    /// - Returns: The contents, or `nil` if they must be read from a file that stays open: it is large, it is changing,
    /// or a link on the path is for the client to follow.
    func loadInParts(path: String, blockSize: FileSize) async throws -> Data? {
        try Task.checkCancellation()
        let context = try requireContext()
        let first: Bridge.FilePart
        do {
            first = try await Bridge.readPart(
                context: context,
                path: path,
                offset: 0,
                count: Int(clamping: blockSize)
            )
        }
        catch let error as SMBError where error.ntStatus == .stoppedOnSymlink {
            return nil
        }
        try Task.checkCancellation()

        guard var result = first.data else { return nil }
        guard !first.isAtEnd else { return result }
        let start = FileOffset(result.count)
        let end = first.version.size
        guard start < end, (end - start) / blockSize < Self.maximumPartCount else { return nil }

        do {
            try await withOrderedBlocks(window: SMBBlockWindow(blockSize: blockSize)) { index in
                let offset = start + FileOffset(index) * blockSize
                return offset < end ? offset ..< min(offset + blockSize, end) : nil
            } process: { (block: Range<FileOffset>) in
                var data = Data()
                while data.count < block.count {
                    try Task.checkCancellation()
                    let part = try await Bridge.readPart(
                        context: context,
                        path: path,
                        offset: block.lowerBound + FileOffset(data.count),
                        count: block.count - data.count
                    )
                    guard part.version == first.version, let bytes = part.data, !bytes.isEmpty else {
                        throw PartsDoNotFit()
                    }
                    data = data.isEmpty ? bytes : data + bytes
                }
                return data
            } consume: { data in
                result.append(data)
                return true
            }
            return result
        }
        catch let error as CancellationError {
            throw error
        }
        catch {
            // Whatever went wrong shows again when the file is opened, unless it was that the file changed.
            return nil
        }
    }
}
