#if canImport(Android)
    import Android
#endif
import Foundation
import SMB2

extension Bridge {
    // MARK: - Filesystem Statistics

    /// The filesystem information classes that ``statVFS(context:path:)`` queries (MS-FSCC 2.5).
    enum FilesystemInformation: Equatable, Sendable {
        case fullSize
        case attribute
        case volume

        var rawValue: UInt8 {
            switch self {
            case .fullSize: UInt8(SMB2_FILE_FS_FULL_SIZE_INFORMATION)
            case .attribute: UInt8(SMB2_FILE_FS_ATTRIBUTE_INFORMATION)
            case .volume: UInt8(SMB2_FILE_FS_VOLUME_INFORMATION)
            }
        }
    }

    /// `FileFsFullSizeInformation` (MS-FSCC 2.5.4).
    struct FilesystemSize: Equatable, Sendable {
        let blocks: UInt64
        /// The free blocks the user may allocate, which a quota can limit.
        let availableBlocks: UInt64
        let freeBlocks: UInt64
        let blockSize: FileSize

        /// Decodes a reply, or returns `nil` when it is too short.
        init?(_ buffer: UnsafeRawBufferPointer) {
            guard buffer.count >= 32 else { return nil }
            blocks = readLittleEndianUInt64(from: buffer, at: 0)
            availableBlocks = readLittleEndianUInt64(from: buffer, at: 8)
            freeBlocks = readLittleEndianUInt64(from: buffer, at: 16)
            // The product of two 32-bit values always fits.
            blockSize = FileSize(readLittleEndianUInt32(from: buffer, at: 24))
                * FileSize(readLittleEndianUInt32(from: buffer, at: 28))
        }
    }

    /// `FileFsAttributeInformation` (MS-FSCC 2.5.1).
    struct FilesystemAttributeInformation: Equatable, Sendable {
        let flags: FilesystemFlags
        let maximumNameLength: UInt32
        let filesystemName: String?

        /// Decodes a reply, or returns `nil` when it is too short.
        init?(_ buffer: UnsafeRawBufferPointer) {
            guard buffer.count >= 12 else { return nil }
            flags = FilesystemFlags(rawValue: readLittleEndianUInt32(from: buffer, at: 0))
            // A signed field on the wire, so a negative length is no length.
            let nameLength = readLittleEndianUInt32(from: buffer, at: 4)
            maximumNameLength = nameLength <= UInt32(Int32.max) ? nameLength : 0
            filesystemName = decodeFilesystemString(
                from: buffer,
                at: 12,
                byteCount: readLittleEndianUInt32(from: buffer, at: 8)
            )
        }
    }

    /// `FileFsVolumeInformation` (MS-FSCC 2.5.9).
    struct FilesystemVolumeInformation: Equatable, Sendable {
        let serialNumber: UInt32
        let volumeName: String?

        /// Decodes a reply, or returns `nil` when it is too short.
        init?(_ buffer: UnsafeRawBufferPointer) {
            guard buffer.count >= 18 else { return nil }
            serialNumber = readLittleEndianUInt32(from: buffer, at: 8)
            volumeName = decodeFilesystemString(
                from: buffer,
                at: 18,
                byteCount: readLittleEndianUInt32(from: buffer, at: 12)
            )
        }
    }

    /// Decodes a UTF-16 string of a filesystem information reply, up to the end of `buffer` or to a terminator some
    /// servers add. An empty string is `nil`.
    private static func decodeFilesystemString(
        from buffer: UnsafeRawBufferPointer,
        at offset: Int,
        byteCount: UInt32
    ) -> String? {
        let length = min(Int(clamping: byteCount), buffer.count - offset)
        var codeUnits: [UInt16] = []
        for index in stride(from: offset, to: offset + length - 1, by: 2) {
            let codeUnit = UInt16(buffer[index]) | (UInt16(buffer[index + 1]) << 8)
            guard codeUnit != 0 else { break }
            codeUnits.append(codeUnit)
        }
        return codeUnits.isEmpty ? nil : String(decoding: codeUnits, as: UTF16.self)
    }

    private static func readLittleEndianUInt64(from buffer: UnsafeRawBufferPointer, at offset: Int) -> UInt64 {
        UInt64(readLittleEndianUInt32(from: buffer, at: offset))
            | (UInt64(readLittleEndianUInt32(from: buffer, at: offset + 4)) << 32)
    }

    /// Returns filesystem statistics for a path, in one round trip.
    static func statVFS(context: Context, path: String) async throws -> VFSStat {
        try await ask(context: context, path: path, requestCount: 5) { context, path in
            let compound = try Compound(
                context: context,
                operation: "filesystemStat",
                opening: OpenRequest(path: path, access: .readAttributes)
            )
            // The required query goes first, so that no server drops it because an optional one failed. A server that
            // refuses one of the others leaves the operation without its values.
            let size = try compound.query(.filesystem(.fullSize), acceptsPartialReply: true) { reply in
                guard let size = FilesystemSize(reply.buffer) else {
                    throw reply.malformed("Server returned no complete filesystem size information")
                }
                return size
            }
            let attributes = try compound.query(
                .filesystem(.attribute),
                acceptsPartialReply: true,
                isRequired: false
            ) { FilesystemAttributeInformation($0.buffer) }
            let volume = try compound.query(
                .filesystem(.volume),
                acceptsPartialReply: true,
                isRequired: false
            ) { FilesystemVolumeInformation($0.buffer) }
            try compound.close()

            return (compound, {
                try VFSStat(size: size.get(), attributes: try? attributes.get(), volume: try? volume.get())
            })
        }
    }
}
