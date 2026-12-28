#if canImport(Android)
    import Android
#endif
import Foundation
import SMB2
import SMB2.Raw

extension Bridge {
    // MARK: - Notify Operations

    private static let defaultNotifyOutputBufferLength: UInt32 = 0xFFFF
    /// By default servicing does not wait for events, so it never holds the context queue; callers wait between polls
    /// off the queue.
    private static let defaultServiceTimeoutMilliseconds: Int32 = 0
    private static let notifyChangeEntryHeaderLength = 12
    private static let maximumNotifyChangeEntryCount = 4096

    private static func _notifyChange(
        context: Context,
        directory: FileHandle,
        flags: NotifyChangeFlags = [],
        filter: NotifyChangeFilter = .all,
        handler: @escaping NotifyChangeHandler
    ) throws -> PendingRequest {
        guard let fileID = try smb2_get_file_id(directory.requireRaw()) else {
            throw SMBError.unknown(
                operation: "smb2_get_file_id",
                message: "Directory file handle does not have a file id"
            )
        }

        var request = smb2_change_notify_request()
        request.flags = flags.rawValue
        request.output_buffer_length = defaultNotifyOutputBufferLength
        request.file_id = fileID.pointee
        request.completion_filter = filter.rawValue

        let state = PendingRequestState(
            operation: "smb2_cmd_change_notify_async",
            handler: handler
        )
        let callbackData = Unmanaged.passRetained(state).toOpaque()

        guard let rawPDU = smb2_cmd_change_notify_async(
            context.raw,
            &request,
            notifyChangeCallback,
            callbackData
        ) else {
            Unmanaged<PendingRequestState>.fromOpaque(callbackData).release()
            throw SMBError.fromBridge(context, operation: "smb2_cmd_change_notify_async")
        }

        // A notify request legitimately waits until something changes. With the command timeout libsmb2 stamps on every
        // PDU, it would fail with STATUS_IO_TIMEOUT after that many idle seconds.
        rawPDU.pointee.timeout = 0
        smb2_queue_pdu(context.raw, rawPDU)

        // libsmb2 frees a request that it could not seal, after calling its callback. Nothing is left to withdraw then.
        let messageID = state.isPending ? smb2_get_pdu_message_id(context.raw, rawPDU) : 0
        return .init(state: state, messageID: messageID)
    }

    /// Starts a one-shot cancellable change notification request for an open directory file handle.
    static func notifyChange(
        context: Context,
        directory: FileHandle,
        flags: NotifyChangeFlags = [],
        filter: NotifyChangeFilter = .all,
        handler: @escaping NotifyChangeHandler
    ) async throws -> PendingRequest {
        try await perform(context: context) {
            try _notifyChange(context: context, directory: directory, flags: flags, filter: filter, handler: handler)
        }
    }

    /// Marks a pending request cancelled so that its completion is ignored, and asks the server to withdraw it.
    ///
    /// The PDU is deliberately not freed: libsmb2 may already be sending it or receiving its reply (`smb2->pdu`), and
    /// freeing it then would leave libsmb2 with a dangling pointer. An SMB2 CANCEL is queued instead, which the next
    /// servicing sends, and the server answers the request with `STATUS_CANCELLED`. A request that has not been sent
    /// yet cannot be cancelled; it still completes on its own — the server answers pending notify requests with
    /// `STATUS_NOTIFY_CLEANUP` when their directory handle is closed, and destroying the context completes any that
    /// remain with `SMB2_STATUS_SHUTDOWN`. Either way, its callback then only releases the retained state.
    private static func _cancel(context: Context, request: PendingRequest) {
        guard request.state.cancel() else {
            return
        }
        queueCancel(context: context, messageID: request.messageID)
    }

    /// Cancels a pending raw SMB2 request if it has not completed yet.
    static func cancel(context: Context, request: PendingRequest) async throws {
        try await perform(context: context) {
            _cancel(context: context, request: request)
        }
    }

    /// Cancels a pending raw SMB2 request without waiting. Used from `deinit`, which cannot await.
    static func cancelInBackground(context: Context, request: PendingRequest) {
        performInBackground(context: context) {
            _cancel(context: context, request: request)
        }
    }

    private static func _serviceEvents(
        context: Context,
        timeoutMilliseconds: Int32 = defaultServiceTimeoutMilliseconds
    ) throws {
        do {
            let revents = try waitForConnectionEvents(
                context: context,
                timeoutMilliseconds: timeoutMilliseconds,
                failureMessage: "poll failed while waiting for SMB2 notification"
            )

            if smb2_service(context.raw, revents) < 0 {
                throw SMBError.fromBridge(context, operation: "smb2_service")
            }
        }
        catch {
            // A failed service call may leave other commands pending on this shared context. Flush their callbacks
            // before their handles or buffers can be reused by another operation.
            _destroyContext(context: context)
            throw error
        }
    }

    /// Services whatever the server has sent: replies, change notifications, and oplock and lease breaks. Used by the
    /// loops that keep an otherwise idle connection serviced (notification watchers and oplock break listeners).
    static func serviceEvents(
        context: Context,
        timeoutMilliseconds: Int32 = defaultServiceTimeoutMilliseconds
    ) async throws {
        // The loop of an open batch services everything the server sends. Enqueuing would only make it drain.
        guard !context.hasOpenBatch else { return }
        try await perform(context: context) {
            try _serviceEvents(context: context, timeoutMilliseconds: timeoutMilliseconds)
        }
    }

    // MARK: - Notify Helpers

    private static let notifyChangeCallback: smb2_command_cb = { rawContext, status, commandData, callbackData in
        guard let callbackData else {
            return
        }

        let state = Unmanaged<PendingRequestState>
            .fromOpaque(callbackData)
            .takeRetainedValue()

        guard let handler = state.complete() else {
            return
        }

        guard let rawContext else {
            handler(.failure(.unknown(
                operation: state.operation,
                message: "Missing SMB2 context in callback"
            )))
            return
        }

        guard status == 0 else {
            handler(.failure(notifyChangeError(rawContext: rawContext, status: status, operation: state.operation)))
            return
        }

        guard let commandData else {
            handler(.success([]))
            return
        }

        handler(decodeNotifyChanges(commandData: commandData))
    }

    private static func decodeNotifyChanges(commandData: UnsafeMutableRawPointer) -> Result<[NotifyChange], SMBError> {
        let reply = commandData.assumingMemoryBound(to: smb2_change_notify_reply.self).pointee

        guard reply.output_buffer_length > 0, let output = reply.output else {
            return .success([])
        }

        let buffer = UnsafeRawBufferPointer(
            start: output,
            count: Int(reply.output_buffer_length)
        )
        return decodeNotifyChanges(buffer)
    }

    static func decodeNotifyChanges(_ buffer: UnsafeRawBufferPointer) -> Result<[NotifyChange], SMBError> {
        var changes: [NotifyChange] = []
        var offset = 0

        for _ in 0 ..< maximumNotifyChangeEntryCount {
            guard offset + notifyChangeEntryHeaderLength <= buffer.count else {
                return .failure(malformedNotifyChangeResponse("Entry header exceeds output buffer length"))
            }

            let nextEntryOffset = readLittleEndianUInt32(from: buffer, at: offset)
            let action = readLittleEndianUInt32(from: buffer, at: offset + 4)
            // Clamping keeps a server-supplied length that does not fit a 32-bit `Int` from trapping; the bounds checks
            // below reject it.
            let nameLength = Int(clamping: readLittleEndianUInt32(from: buffer, at: offset + 8))
            let nameOffset = offset + notifyChangeEntryHeaderLength

            guard nameLength % 2 == 0,
                  nameLength <= buffer.count - nameOffset else {
                return .failure(malformedNotifyChangeResponse("Entry name exceeds output buffer length"))
            }

            changes.append(NotifyChange(
                action: NotifyChangeAction(rawValue: action),
                name: decodeNotifyChangeName(from: buffer, offset: nameOffset, byteCount: nameLength)
            ))

            guard nextEntryOffset != 0 else {
                return .success(changes)
            }

            let nextOffsetDelta = Int(clamping: nextEntryOffset)
            guard nextOffsetDelta >= notifyChangeEntryHeaderLength + nameLength,
                  nextOffsetDelta % 4 == 0,
                  nextOffsetDelta <= buffer.count - offset else {
                return .failure(malformedNotifyChangeResponse("Entry offset is not monotonic within output buffer"))
            }

            offset += nextOffsetDelta
        }

        return .failure(malformedNotifyChangeResponse("Entry count exceeded defensive limit"))
    }

    static func readLittleEndianUInt32(from buffer: UnsafeRawBufferPointer, at offset: Int) -> UInt32 {
        UInt32(buffer[offset])
            | (UInt32(buffer[offset + 1]) << 8)
            | (UInt32(buffer[offset + 2]) << 16)
            | (UInt32(buffer[offset + 3]) << 24)
    }

    private static func decodeNotifyChangeName(
        from buffer: UnsafeRawBufferPointer,
        offset: Int,
        byteCount: Int
    ) -> String {
        var codeUnits: [UInt16] = []
        codeUnits.reserveCapacity(byteCount / 2)

        var index = offset
        let end = offset + byteCount
        while index < end {
            let codeUnit = UInt16(buffer[index]) | (UInt16(buffer[index + 1]) << 8)
            // Code unit by code unit: a separator before a combining mark is part of one `Character` with it.
            codeUnits.append(codeUnit == UInt16(UInt8(ascii: "\\")) ? UInt16(UInt8(ascii: "/")) : codeUnit)
            index += 2
        }

        return String(decoding: codeUnits, as: UTF16.self)
    }

    private static func malformedNotifyChangeResponse(_ message: String) -> SMBError {
        .unknown(
            operation: "smb2_decode_filenotifychangeinformation",
            message: message
        )
    }

    private static func notifyChangeError(
        rawContext: UnsafeMutablePointer<smb2_context>,
        status: Int32,
        operation: String
    ) -> SMBError {
        let rawStatus = UInt32(bitPattern: status)
        let message = smb2_get_error(rawContext).map(String.init(cString:)) ?? ""

        return .ntStatus(SMBStatus(rawValue: rawStatus), posixCode: nil, operation: operation, message: message)
    }
}
