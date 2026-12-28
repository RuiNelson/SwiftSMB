#if canImport(Android)
    import Android
#endif
import Foundation
import SMB2
import SMB2.Raw

extension Bridge {
    // MARK: - Replacing Rename

    private final class ReplacingRenameState: PendingOperationState {
        /// The status of the open, or else of the rename. The close has none: by then the rename has its answer.
        var status: Int32 = SMB2_STATUS_SUCCESS
        var isFinished = false
    }

    /// Of the open and of the rename. When the open fails, the server fails the rename with it, and the first status
    /// is the one kept.
    private static let replacingRenameCallback: smb2_command_cb = { _, status, _, callbackData in
        guard let callbackData else { return }
        Unmanaged<ReplacingRenameState>.fromOpaque(callbackData).takeUnretainedValue().recordStatus(status)
    }

    private static let replacingRenameCloseCallback: smb2_command_cb = { _, _, _, callbackData in
        guard let callbackData else { return }
        Unmanaged<ReplacingRenameState>.fromOpaque(callbackData).takeUnretainedValue().isFinished = true
    }

    /// `smb2_rename` always sends `ReplaceIfExists = 0`, so this sends the same compound (open, set the rename
    /// information, close) with the raw commands and `ReplaceIfExists = 1`.
    private static func _renameReplacing(context: Context, oldPath: String, newPath: String) throws {
        let operation = "SMB2_FILE_RENAME_INFORMATION"
        try context.requireWritable(operation: operation)
        let state = ReplacingRenameState()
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
        createRequest.desired_access = UInt32(SMB2_DELETE | SMB2_FILE_READ_ATTRIBUTES)
        createRequest.share_access = UInt32(SMB2_FILE_SHARE_READ | SMB2_FILE_SHARE_WRITE | SMB2_FILE_SHARE_DELETE)
        createRequest.create_disposition = UInt32(SMB2_FILE_OPEN)

        // libsmb2 encodes both names, with `\` between their components, before each command is returned.
        let pdu = oldPath.withCString { oldPathPointer in
            createRequest.name = oldPathPointer
            return smb2_cmd_create_async(context.raw, &createRequest, replacingRenameCallback, callbackData)
        }
        guard let pdu else {
            throw SMBError.fromBridge(context, operation: "smb2_cmd_create_async")
        }

        let setInfoPDU = newPath.withCString { newPathPointer in
            newPathPointer.withMemoryRebound(to: UInt8.self, capacity: newPath.utf8.count + 1) { newName in
                var renameInformation = smb2_file_rename_info(replace_if_exist: 1, file_name: newName)
                return withUnsafeMutablePointer(to: &renameInformation) { renameInformationPointer in
                    var setInfoRequest = smb2_set_info_request()
                    setInfoRequest.info_type = UInt8(SMB2_0_INFO_FILE)
                    setInfoRequest.file_info_class = UInt8(SMB2_FILE_RENAME_INFORMATION)
                    setInfoRequest.file_id = FileID.allOnes.raw
                    setInfoRequest.input_data = UnsafeMutableRawPointer(renameInformationPointer)
                    return smb2_cmd_set_info_async(
                        context.raw,
                        &setInfoRequest,
                        replacingRenameCallback,
                        callbackData
                    )
                }
            }
        }
        guard let setInfoPDU else {
            smb2_free_pdu(context.raw, pdu)
            throw SMBError.fromBridge(context, operation: "smb2_cmd_set_info_async")
        }
        smb2_add_compound_pdu(context.raw, pdu, setInfoPDU)

        var closeRequest = smb2_close_request(flags: 0, file_id: FileID.allOnes.raw)
        guard let closePDU = smb2_cmd_close_async(
            context.raw,
            &closeRequest,
            replacingRenameCloseCallback,
            callbackData
        ) else {
            smb2_free_pdu(context.raw, pdu)
            throw SMBError.fromBridge(context, operation: "smb2_cmd_close_async")
        }
        smb2_add_compound_pdu(context.raw, pdu, closePDU)

        smb2_queue_pdu(context.raw, pdu)
        isQueued = true
        try serviceUntilFinished(context: context, state: state)

        if state.status != SMB2_STATUS_SUCCESS {
            throw SMBError.fromBridge(context, operation: operation, status: state.status)
        }
    }

    /// Renames or moves an entry, and has the server replace a file that exists at `newPath`, in one step: other
    /// clients find either file there.
    ///
    /// The server refuses to replace a directory or a file that is open, usually with `STATUS_ACCESS_DENIED`. Both
    /// entries then stay as they were.
    static func renameReplacing(context: Context, oldPath: String, newPath: String) async throws {
        try await perform(context: context) {
            try _renameReplacing(context: context, oldPath: oldPath, newPath: newPath)
        }
    }
}
