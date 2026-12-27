#if canImport(Android)
    import Android
#endif
import Foundation
import SMB2
import SMB2.Raw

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

    private final class FilesystemStatState: PendingOperationState {
        var status: Int32 = SMB2_STATUS_SUCCESS
        var isFinished = false
        let context: Context
        var size: FilesystemSize?
        var attributes: FilesystemAttributeInformation?
        var volume: FilesystemVolumeInformation?

        init(context: Context) {
            self.context = context
        }

        /// Hands `decode` the bytes of a query reply and frees what libsmb2 decoded of it. Must run in the query's
        /// callback.
        func receive(
            status: Int32,
            commandData: UnsafeMutableRawPointer?,
            _ decode: (UnsafeRawBufferPointer) -> Void
        ) {
            // The other statuses come with an error reply, or with none.
            guard status == SMB2_STATUS_SUCCESS || UInt32(bitPattern: status) == SMBStatus.bufferOverflow.rawValue,
                  let commandData else {
                return
            }
            let reply = commandData.assumingMemoryBound(to: smb2_query_info_reply.self).pointee
            if let decoded = reply.output_buffer {
                smb2_free_data(context.raw, decoded)
            }
            context.withReceivedOutputBuffer(
                offset: Int(reply.output_buffer_offset),
                count: Int(clamping: reply.output_buffer_length),
                decode
            )
        }
    }

    private static let filesystemStatCreateCallback: smb2_command_cb = { _, status, _, callbackData in
        guard let callbackData else { return }
        Unmanaged<FilesystemStatState>.fromOpaque(callbackData).takeUnretainedValue().recordStatus(status)
    }

    private static let filesystemStatSizeCallback: smb2_command_cb = { _, status, commandData, callbackData in
        guard let callbackData else { return }
        let state = Unmanaged<FilesystemStatState>.fromOpaque(callbackData).takeUnretainedValue()
        state.recordStatus(status)
        state.receive(status: status, commandData: commandData) { state.size = FilesystemSize($0) }
    }

    // The next two are optional: a server that refuses them leaves the operation without their values.

    private static let filesystemStatAttributeCallback: smb2_command_cb = { _, status, commandData, callbackData in
        guard let callbackData else { return }
        let state = Unmanaged<FilesystemStatState>.fromOpaque(callbackData).takeUnretainedValue()
        state.receive(status: status, commandData: commandData) {
            state.attributes = FilesystemAttributeInformation($0)
        }
    }

    private static let filesystemStatVolumeCallback: smb2_command_cb = { _, status, commandData, callbackData in
        guard let callbackData else { return }
        let state = Unmanaged<FilesystemStatState>.fromOpaque(callbackData).takeUnretainedValue()
        state.receive(status: status, commandData: commandData) { state.volume = FilesystemVolumeInformation($0) }
    }

    private static let filesystemStatCloseCallback: smb2_command_cb = { _, status, _, callbackData in
        guard let callbackData else { return }
        let state = Unmanaged<FilesystemStatState>.fromOpaque(callbackData).takeUnretainedValue()
        // Once the size is known, a failed close, which a server may also answer because an optional query before it
        // failed, takes nothing from the result.
        state.finish(state.size == nil ? status : SMB2_STATUS_SUCCESS)
    }

    /// Creates the PDU that asks for one filesystem information class of the file opened earlier in the compound.
    ///
    /// libsmb2 takes a reply it cannot decode for a broken connection, and its decoder rejects a
    /// `FileFsAttributeInformation` of less than 20 bytes, which is what a filesystem with a name of up to three
    /// characters ("FAT", "UDF") gives. So libsmb2 is told to decode the reply as `FileStandardInformation`, which
    /// accepts any length, and the callback decodes the bytes received (``FilesystemStatState/receive``) instead. The
    /// request is already encoded by then, so the server still gets the right class.
    private static func filesystemQueryPDU(
        context: Context,
        information: FilesystemInformation,
        callback: smb2_command_cb,
        callbackData: UnsafeMutableRawPointer
    ) throws -> UnsafeMutablePointer<smb2_pdu> {
        var request = smb2_query_info_request()
        request.info_type = UInt8(SMB2_0_INFO_FILESYSTEM)
        request.file_info_class = information.rawValue
        request.output_buffer_length = 4096
        request.file_id = FileID.allOnes.raw
        guard let pdu = smb2_cmd_query_info_async(context.raw, &request, callback, callbackData) else {
            throw SMBError.fromBridge(context, operation: "smb2_cmd_query_info_async")
        }
        pdu.pointee.info_type = UInt8(SMB2_0_INFO_FILE)
        pdu.pointee.file_info_class = UInt8(SMB2_FILE_STANDARD_INFORMATION)
        return pdu
    }

    private static func _statVFS(context: Context, path: String) throws -> VFSStat {
        let operation = "filesystemStat"
        let state = FilesystemStatState(context: context)
        let callbackData = Unmanaged.passRetained(state).toOpaque()
        var isQueued = false
        defer {
            if !isQueued {
                state.isFinished = true
            }
            releaseWhenFinished(state, callbackData)
        }

        var createRequest = smb2_create_request()
        createRequest.requested_oplock_level = UInt8(SMB2_OPLOCK_LEVEL_NONE)
        createRequest.impersonation_level = UInt32(SMB2_IMPERSONATION_IMPERSONATION)
        createRequest.desired_access = UInt32(SMB2_FILE_READ_ATTRIBUTES)
        createRequest.share_access = UInt32(SMB2_FILE_SHARE_READ | SMB2_FILE_SHARE_WRITE | SMB2_FILE_SHARE_DELETE)
        createRequest.create_disposition = UInt32(SMB2_FILE_OPEN)

        try path.withCString { pathPointer in
            createRequest.name = pathPointer
            guard let pdu = smb2_cmd_create_async(
                context.raw,
                &createRequest,
                filesystemStatCreateCallback,
                callbackData
            ) else {
                throw SMBError.fromBridge(context, operation: "smb2_cmd_create_async")
            }

            do {
                // The required query goes first, so that no server drops it because an optional one failed.
                let queries: [(FilesystemInformation, smb2_command_cb)] = [
                    (.fullSize, filesystemStatSizeCallback),
                    (.attribute, filesystemStatAttributeCallback),
                    (.volume, filesystemStatVolumeCallback),
                ]
                for (information, callback) in queries {
                    try smb2_add_compound_pdu(context.raw, pdu, filesystemQueryPDU(
                        context: context,
                        information: information,
                        callback: callback,
                        callbackData: callbackData
                    ))
                }

                var closeRequest = smb2_close_request(flags: 0, file_id: FileID.allOnes.raw)
                guard let closePDU = smb2_cmd_close_async(
                    context.raw,
                    &closeRequest,
                    filesystemStatCloseCallback,
                    callbackData
                ) else {
                    throw SMBError.fromBridge(context, operation: "smb2_cmd_close_async")
                }
                smb2_add_compound_pdu(context.raw, pdu, closePDU)
            }
            catch {
                smb2_free_pdu(context.raw, pdu)
                throw error
            }

            smb2_queue_pdu(context.raw, pdu)
            isQueued = true
            try serviceUntilFinished(context: context, state: state)
        }

        if state.status != SMB2_STATUS_SUCCESS {
            throw SMBError.fromBridge(context, operation: operation, status: state.status)
        }
        guard let size = state.size else {
            throw SMBError.ntStatus(
                .invalidNetworkResponse,
                posixCode: nil,
                operation: operation,
                message: "Server returned no complete filesystem size information"
            )
        }
        return VFSStat(size: size, attributes: state.attributes, volume: state.volume)
    }

    /// Returns filesystem statistics for a path, in one round trip.
    static func statVFS(context: Context, path: String) async throws -> VFSStat {
        try await perform(context: context) {
            try _statVFS(context: context, path: path)
        }
    }
}
