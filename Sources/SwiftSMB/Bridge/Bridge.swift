#if canImport(Android)
    import Android
#endif
import Foundation
import SMB2
import SMB2.Raw

/// Central bridge class for all libsmb2 operations.
class Bridge {
    // MARK: - Synchronization

    // ⚠️
    //
    // `libsmb2` contexts are not thread-safe. Every call that touches a shared context runs on that context's serial
    // queue through `perform(on:_:)`, so operations on one context are serialized while different contexts run in
    // parallel. Creating and destroying contexts additionally takes `lifecycleLock`, because `smb2_init_context`
    // reseeds the process-wide `srandom` state. (Client contexts no longer go on libsmb2's active-context list.)
    //
    // Blocking libsmb2 calls never run on the Swift concurrency cooperative pool: callers suspend while the work runs
    // on the context queue. Positional reads and writes, and stats, overlap instead (`Bridge-Overlapped.swift`).

    /// Serializes libsmb2 calls that mutate process-wide state.
    private static let lifecycleLock = Protected((), label: "com.ruinelson.SwiftSMB.bridge.lifecycle")

    /// Runs `body` on the context's serial queue and returns its result.
    ///
    /// Throws ``SMBMisuseError/clientUsedAfterClosing`` without running `body` if the context has already
    /// been destroyed. Task cancellation is not checked, so cleanup operations still run in cancelled tasks.
    @discardableResult
    static func perform<T: Sendable>(
        context: Context,
        _ body: @escaping @Sendable () throws -> T
    ) async throws -> T {
        let assertsOnMisuse = SMBMisuseScope.assertsOnMisuse
        return try await withCheckedThrowingContinuation { continuation in
            context.enqueue {
                guard context.isAlive else {
                    smbMisuseAssertion(.clientUsedAfterClosing, asserts: assertsOnMisuse)
                    continuation.resume(throwing: SMBMisuseError.clientUsedAfterClosing)
                    return
                }
                continuation.resume(with: Result {
                    try settleWithdrawnRequests(context: context)
                    clearError(context: context)
                    return try body()
                })
            }
        }
    }

    /// Clears the context's last error string and NT status. Must run on the context queue.
    ///
    /// libsmb2 keeps both until another failure overwrites them, and ``SMBError/fromBridge(_:operation:status:)``
    /// prefers the NT status over the status an operation reports. Clearing them before each operation keeps a failure
    /// from being reported with the status and message of an earlier, unrelated one.
    static func clearError(context: Context) {
        context.clearError()
    }

    /// Enqueues `body` on the context's serial queue without waiting for it. Used from `deinit`, which cannot await.
    ///
    /// `body` is skipped if the context has been destroyed by the time it runs.
    static func performInBackground(context: Context, _ body: @escaping @Sendable () -> Void) {
        context.enqueue {
            guard context.isAlive, (try? settleWithdrawnRequests(context: context)) != nil else {
                return
            }
            body()
        }
    }

    /// Waits until every operation already enqueued on the context has finished.
    static func waitForPendingOperations(context: Context) async {
        await withCheckedContinuation { continuation in
            context.enqueue {
                continuation.resume()
            }
        }
    }

    // MARK: - Context Management

    /// Creates a new libsmb2 context.
    ///
    /// The new context is not shared yet, so this runs on the caller's thread.
    ///
    /// - Parameter snapshot: The time of the snapshot to read, or `nil` to read and change the share as it is.
    static func createContext(snapshot: FileTime? = nil) throws -> Context {
        installGCMSeal
        installNetworking
        guard let raw = lifecycleLock.withLock({ _ in smb2_init_context() }) else {
            throw SMBError.contextCreationFailed
        }

        let context = Context(raw: raw, snapshot: snapshot)
        installOpLockBreakCallback(context: context)
        return context
    }

    /// Closes the active connection for a context without destroying the context.
    static func closeContext(context: Context) async {
        await SMBMisuseScope.$assertsOnMisuse.withValue(false) {
            try? await perform(context: context) {
                closeOwnedHandles(context: context)
                guard context.isAlive else { return }
                smb2_close_context(context.raw)
            }
        }
    }

    /// Destroys a context and marks it dead. Must run on the context queue, or on a context that was never shared.
    static func _destroyContext(context: Context) {
        guard context.isAlive else { return }
        context.isAlive = false
        // libsmb2 tracks every open `smb2fh` on its context and frees the ones still open in `smb2_destroy_context`,
        // after the pending callbacks have run. Detach them from the Swift handles so nothing uses them afterwards, and
        // never free them here: that would be a double free.
        for file in context.fileHandles.values {
            _ = file.takeRaw()
        }
        context.fileHandles.removeAll()
        lifecycleLock.withLock { _ in
            smb2_destroy_context(context.raw)
        }
    }

    /// Destroys a libsmb2 context and any resources it owns.
    ///
    /// Destroying an already destroyed context does nothing. Operations enqueued afterwards fail with
    /// ``SMBMisuseError/clientUsedAfterClosing``.
    static func destroyContext(context: Context) async {
        context.markClosing()
        await SMBMisuseScope.$assertsOnMisuse.withValue(false) {
            try? await perform(context: context) {
                _destroyContext(context: context)
            }
        }
    }

    /// Destroys a context without waiting for what its queue is doing, such as a name lookup that cannot be
    /// interrupted.
    static func destroyContextInBackground(context: Context) {
        context.markClosing()
        performInBackground(context: context) {
            _destroyContext(context: context)
        }
    }

    /// Disconnects from the share, then closes and destroys the context, as one queue operation.
    ///
    /// Doing all three in one step means no other operation can run on a disconnected or closed context in between;
    /// operations enqueued afterwards fail with ``SMBMisuseError/clientUsedAfterClosing``. The context is
    /// destroyed even if the disconnect fails, and the disconnect error is rethrown.
    ///
    /// A request still waiting on the server, such as a blocking lock, is withdrawn first instead of holding the
    /// shutdown back.
    static func shutdown(context: Context) async throws {
        context.markClosing()
        try await SMBMisuseScope.$assertsOnMisuse.withValue(false) {
            do {
                try await perform(context: context) {
                    try _shutdown(context: context)
                }
            }
            catch SMBMisuseError.clientUsedAfterClosing {
                return
            }
        }
    }

    /// Disconnects, closes, and destroys a context without waiting. Used from `deinit`, which cannot await.
    static func teardownInBackground(context: Context) {
        context.markClosing()
        performInBackground(context: context) {
            _ = try? _shutdown(context: context)
        }
    }

    private static func _shutdown(context: Context) throws {
        defer {
            if context.isAlive {
                smb2_close_context(context.raw)
                _destroyContext(context: context)
            }
        }
        closeOwnedHandles(context: context)
        guard context.isAlive else {
            throw SMBError.connectionClosed
        }
        try _disconnectShare(context: context)
    }

    /// Closes all registered files while their context is still connected. Must run on the context queue.
    ///
    /// Open directories have nothing to free here, and the server closes them with the connection.
    private static func closeOwnedHandles(context: Context) {
        for file in Array(context.fileHandles.values) {
            guard context.isAlive else { return }
            try? _close(context: context, file: file)
        }
    }

    // MARK: - Configuration

    /// Sets the command timeout of a context, in seconds. `0` disables it.
    static func setTimeout(context: Context, seconds: Int) async throws {
        try await perform(context: context) {
            smb2_set_timeout(context.raw, Int32(clamping: seconds))
        }
    }

    /// Sets the command timeout of a context to what `seconds` returns once the call reaches the context queue, in
    /// seconds. `0` disables it.
    ///
    /// Reading the value on the queue lets changes made from several places without awaiting (the keep-alive starts and
    /// stops synchronously) leave the context with the latest one, whatever order their calls are enqueued in.
    static func setTimeout(context: Context, seconds: @escaping @Sendable () -> Int) async throws {
        try await perform(context: context) {
            smb2_set_timeout(context.raw, Int32(clamping: seconds()))
        }
    }

    /// Like the `setTimeout(context:seconds:)` that takes a closure, without waiting for it. Skipped once the context
    /// is destroyed.
    static func setTimeoutInBackground(context: Context, seconds: @escaping @Sendable () -> Int) {
        performInBackground(context: context) {
            smb2_set_timeout(context.raw, Int32(clamping: seconds()))
        }
    }

    /// Returns the command timeout of a context, in seconds.
    static func timeout(context: Context) async throws -> Int {
        try await perform(context: context) {
            Int(context.commandTimeoutSeconds)
        }
    }

    /// Returns the version of the linked libsmb2. Touches no context or process-wide state, so it needs no queue.
    static func libraryVersion() -> LibraryVersion {
        var version = smb2_libversion()
        smb2_get_libsmb2Version(&version)
        return .init(version)
    }

    /// Sets the dialects a context offers when it negotiates.
    static func setDialect(context: Context, dialect: DialectPreference) async throws {
        try await perform(context: context) {
            switch dialect {
            case let .atLeast(minimum):
                swiftsmb_set_min_version(context.raw, minimum.negotiateVersion)
            default:
                smb2_set_version(context.raw, dialect.rawValue)
            }
        }
    }

    static func _dialect(context: Context) -> DialectRevision {
        .init(rawValue: smb2_get_dialect(context.raw))
    }

    /// Returns the dialect a context negotiated.
    static func dialect(context: Context) async throws -> DialectRevision {
        try await perform(context: context) {
            _dialect(context: context)
        }
    }

    static func _setSecurityMode(context: Context, mode: SecurityMode) {
        smb2_set_security_mode(context.raw, mode.rawValue)
    }

    /// Sets the SMB signing negotiation flags of a context.
    static func setSecurityMode(context: Context, mode: SecurityMode) async throws {
        try await perform(context: context) {
            _setSecurityMode(context: context, mode: mode)
        }
    }

    /// Explicitly requires or disables SMB3 encryption for a context.
    ///
    /// Not calling this function leaves libsmb2's automatic encryption negotiation in effect.
    static func setSeal(context: Context, enabled: Bool) async throws {
        try await perform(context: context) {
            smb2_set_seal(context.raw, enabled ? 1 : 0)
        }
    }

    /// Returns the server GUID negotiated for a connected context as a native Swift UUID.
    // Qualified: on Windows the SMB2 module pulls in <windows.h>, whose own `UUID` would make the name ambiguous.
    static func serverGUID(context: Context) async throws -> Foundation.UUID {
        try await perform(context: context) {
            guard let rawGUID = smb2_get_server_guid(context.raw) else {
                return Foundation.UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
            }

            var bytes = Array(UnsafeRawBufferPointer(start: rawGUID, count: 16))
            // SMB transmits the first three GUID fields in little-endian order. Foundation.UUID expects canonical byte
            // order, so normalize those fields before constructing the value.
            bytes.swapAt(0, 3)
            bytes.swapAt(1, 2)
            bytes.swapAt(4, 5)
            bytes.swapAt(6, 7)
            return Foundation.UUID(uuid: (
                bytes[0],
                bytes[1],
                bytes[2],
                bytes[3],
                bytes[4],
                bytes[5],
                bytes[6],
                bytes[7],
                bytes[8],
                bytes[9],
                bytes[10],
                bytes[11],
                bytes[12],
                bytes[13],
                bytes[14],
                bytes[15]
            ))
        }
    }

    /// Enables or disables required SMB signing for a context.
    static func setSign(context: Context, required: Bool) async throws {
        try await perform(context: context) {
            smb2_set_sign(context.raw, required ? 1 : 0)
        }
    }

    /// Sets the authentication mechanism of a context.
    static func setAuthentication(context: Context, method: AuthenticationMethod) async throws {
        try await perform(context: context) {
            smb2_set_authentication(context.raw, method.rawValue)
        }
    }

    /// Sets the username used for authentication.
    static func setUser(context: Context, user: String) async throws {
        try await perform(context: context) {
            user.withCString { smb2_set_user(context.raw, $0) }
        }
    }

    /// Returns the username currently configured on a context.
    static func user(context: Context) async throws -> String? {
        try await perform(context: context) {
            smb2_get_user(context.raw).map(String.init(cString:))
        }
    }

    /// Sets the password used for authentication.
    static func setPassword(context: Context, password: String) async throws {
        try await perform(context: context) {
            password.withCString { smb2_set_password(context.raw, $0) }
        }
    }

    /// Loads the password from the NTLM_USER_FILE credential file if available.
    static func setPasswordFromFile(context: Context) async throws {
        try await perform(context: context) {
            smb2_set_password_from_file(context.raw)
        }
    }

    /// Sets the authentication domain of a context.
    static func setDomain(context: Context, domain: String) async throws {
        try await perform(context: context) {
            domain.withCString { smb2_set_domain(context.raw, $0) }
        }
    }

    /// Returns the authentication domain currently configured on a context.
    static func domain(context: Context) async throws -> String? {
        try await perform(context: context) {
            smb2_get_domain(context.raw).map(String.init(cString:))
        }
    }

    /// Sets the workstation name used for authentication.
    static func setWorkstation(context: Context, workstation: String) async throws {
        try await perform(context: context) {
            workstation.withCString { smb2_set_workstation(context.raw, $0) }
        }
    }

    /// Returns the workstation name currently configured on a context.
    static func workstation(context: Context) async throws -> String? {
        try await perform(context: context) {
            smb2_get_workstation(context.raw).map(String.init(cString:))
        }
    }

    // MARK: - Connection

    static func _disconnectShare(context: Context) throws {
        try performStatus(context: context, operation: "smb2_disconnect_share", endsConnection: true) {
            smb2_disconnect_share_async(context.raw, $0, $1)
        }
    }

    /// Disconnects a context from its current share.
    static func disconnectShare(context: Context) async throws {
        try await perform(context: context) {
            try _disconnectShare(context: context)
        }
    }

    /// Selects a previously connected tree ID for subsequent requests.
    static func selectTreeID(context: Context, treeID: UInt32) async throws {
        try await perform(context: context) {
            try check(smb2_select_tree_id(context.raw, treeID), context: context, operation: "smb2_select_tree_id")
        }
    }

    private static func _sessionID(context: Context) throws -> UInt64 {
        var sessionID: UInt64 = 0
        try check(smb2_get_session_id(context.raw, &sessionID), context: context, operation: "smb2_get_session_id")
        return sessionID
    }

    /// Returns the SMB session ID for a context.
    static func sessionID(context: Context) async throws -> UInt64 {
        try await perform(context: context) {
            try _sessionID(context: context)
        }
    }

    // MARK: - File Operations

    private final class CloseState: PendingOperationState {
        var status: Int32 = SMB2_STATUS_SUCCESS
        var isFinished = false
    }

    private static let closeCallback: smb2_command_cb = { _, status, _, callbackData in
        guard let callbackData else { return }
        Unmanaged<CloseState>.fromOpaque(callbackData).takeUnretainedValue().finish(status)
    }

    private static func _close(context: Context, file: FileHandle) throws {
        guard context.isAlive, let raw = file.takeRaw() else { return }
        context.fileHandles.removeValue(forKey: ObjectIdentifier(file))
        let state = CloseState()
        let callbackData = Unmanaged.passRetained(state).toOpaque()
        defer { releaseWhenFinished(state, callbackData) }
        let status = smb2_close_async(context.raw, raw, closeCallback, callbackData)
        guard status == 0 else {
            // The close callback never runs, so libsmb2 keeps the handle on the context's list and frees it in
            // `smb2_destroy_context`. Freeing it here would leave a dangling entry on that list.
            state.finish(status)
            throw SMBError.fromBridge(context, operation: "smb2_close", status: status)
        }
        try serviceUntilFinished(context: context, state: state)
        try check(state.status, context: context, operation: "smb2_close")
    }

    /// Closes an open file handle.
    static func close(context: Context, file: FileHandle) async throws {
        try await perform(context: context) {
            try _close(context: context, file: file)
        }
    }

    /// Closes an open file handle without waiting. Used from `deinit`, which cannot await.
    static func closeInBackground(context: Context, file: FileHandle) {
        performInBackground(context: context) {
            _ = try? _close(context: context, file: file)
        }
    }

    private static func _sync(context: Context, file: FileHandle) throws {
        let raw = try file.requireRaw()
        try performStatus(context: context, operation: "smb2_fsync") {
            smb2_fsync_async(context.raw, raw, $0, $1)
        }
    }

    /// Flushes pending writes for an open file handle.
    static func sync(context: Context, file: FileHandle) async throws {
        try await perform(context: context) {
            try _sync(context: context, file: file)
        }
    }

    private static func _maxReadSize(context: Context) -> UInt32 {
        smb2_get_max_read_size(context.raw)
    }

    /// Returns the maximum read size supported by the connected server.
    static func maxReadSize(context: Context) async throws -> UInt32 {
        try await perform(context: context) {
            _maxReadSize(context: context)
        }
    }

    private static func _maxWriteSize(context: Context) -> UInt32 {
        smb2_get_max_write_size(context.raw)
    }

    /// Returns the maximum write size supported by the connected server.
    static func maxWriteSize(context: Context) async throws -> UInt32 {
        try await perform(context: context) {
            _maxWriteSize(context: context)
        }
    }

    private final class FileIOState: PendingOperationState {
        var status: Int32 = SMB2_STATUS_SUCCESS
        var isFinished = false
        let buffer: UnsafeMutablePointer<UInt8>

        init(count: Int) {
            buffer = .allocate(capacity: count)
        }

        deinit {
            buffer.deallocate()
        }
    }

    private static let fileIOCallback: smb2_command_cb = { _, status, _, callbackData in
        guard let callbackData else { return }
        Unmanaged<FileIOState>.fromOpaque(callbackData).takeUnretainedValue().finish(status)
    }

    /// Owns the read buffer until its callback finishes, including when servicing fails before the reply arrives.
    private static func readData(
        count: Int,
        context: Context,
        operation: String,
        _ body: (UnsafeMutablePointer<UInt8>, smb2_command_cb, UnsafeMutableRawPointer) -> Int32
    ) throws -> Data {
        let state = FileIOState(count: count)
        let callbackData = Unmanaged.passRetained(state).toOpaque()
        defer { releaseWhenFinished(state, callbackData) }
        let status = body(state.buffer, fileIOCallback, callbackData)
        guard status == 0 else {
            state.finish(status)
            throw SMBError.fromBridge(context, operation: operation, status: status)
        }
        try serviceUntilFinished(context: context, state: state)
        let bytesRead = try Int(check(state.status, context: context, operation: operation))
        guard bytesRead <= count else {
            throw SMBError.unknown(operation: operation, message: "Server returned more bytes than requested")
        }
        return Data(bytes: state.buffer, count: bytesRead)
    }

    /// Owns the write buffer until its callback finishes, including when servicing fails before the reply arrives.
    private static func writeData(
        _ data: Data,
        context: Context,
        operation: String,
        _ body: (UnsafeMutablePointer<UInt8>, smb2_command_cb, UnsafeMutableRawPointer) -> Int32
    ) throws -> Int {
        let state = FileIOState(count: data.count)
        data.copyBytes(to: state.buffer, count: data.count)
        let callbackData = Unmanaged.passRetained(state).toOpaque()
        defer { releaseWhenFinished(state, callbackData) }
        let status = body(state.buffer, fileIOCallback, callbackData)
        guard status == 0 else {
            state.finish(status)
            throw SMBError.fromBridge(context, operation: operation, status: status)
        }
        try serviceUntilFinished(context: context, state: state)
        let bytesWritten = try Int(check(state.status, context: context, operation: operation))
        guard bytesWritten <= data.count else {
            throw SMBError.unknown(operation: operation, message: "Server accepted more bytes than provided")
        }
        return bytesWritten
    }

    /// Reads up to `count` bytes from the current file offset.
    ///
    /// - Returns: The bytes read. An empty value indicates end of file.
    static func read(context: Context, file: FileHandle, count: Int) async throws -> Data {
        let byteCount = try count.asUInt32(operation: "smb2_read")
        return try await perform(context: context) {
            let raw = try file.requireRaw()
            guard byteCount > 0 else { return Data() }
            return try readData(count: count, context: context, operation: "smb2_read") {
                smb2_read_async(context.raw, raw, $0, byteCount, $1, $2)
            }
        }
    }

    /// Writes bytes at the current file offset.
    ///
    /// - Returns: The number of bytes the server accepted, which may be fewer than `data.count`.
    static func write(context: Context, file: FileHandle, data: Data) async throws -> Int {
        let byteCount = try data.count.asUInt32(operation: "smb2_write")
        return try await perform(context: context) {
            let raw = try file.requireRaw()
            guard byteCount > 0 else { return 0 }
            if file.appendsWrites {
                // libsmb2 ignores O_APPEND. Refresh the end on every write so reopening or seeking an append handle
                // never overwrites the existing contents.
                let size = try _fileSize(context: context, file: file)
                let destination = try seekDestination(from: size, offset: 0)
                _ = smb2_lseek(context.raw, raw, Int64(destination), SEEK_SET, nil)
            }
            return try writeData(data, context: context, operation: "smb2_write") {
                smb2_write_async(context.raw, raw, $0, byteCount, $1, $2)
            }
        }
    }

    private static func _seek(
        context: Context,
        file: FileHandle,
        offset: FileOffset,
        whence: Int32
    ) throws -> FileOffset {
        let raw = try file.requireRaw()
        let base: FileOffset
        switch whence {
        case SEEK_SET:
            base = 0
        case SEEK_CUR:
            var previousOffset: FileOffset = 0
            let status = smb2_lseek(context.raw, raw, 0, SEEK_CUR, &previousOffset)
            guard status >= 0 else {
                throw SMBError.fromBridge(context, operation: "smb2_lseek", status: Int32(clamping: status))
            }
            base = previousOffset
        case SEEK_END:
            base = try _fileSize(context: context, file: file)
        default:
            throw SMBError.posix(
                code: POSIXErrorCode.EINVAL.rawValue,
                operation: "smb2_lseek",
                message: "Invalid seek origin"
            )
        }
        // libsmb2 performs unchecked signed addition and changes the position before validating SEEK_END. Calculate the
        // destination first, and use an absolute seek so a failure never corrupts the current position.
        let destination = try seekDestination(from: base, offset: offset)
        var currentOffset: FileOffset = 0
        let status = smb2_lseek(context.raw, raw, Int64(destination), SEEK_SET, &currentOffset)
        guard status >= 0 else {
            throw SMBError.fromBridge(context, operation: "smb2_lseek", status: Int32(clamping: status))
        }

        return currentOffset
    }

    /// The position `offset` bytes past `base`, which must fit in the signed offset libsmb2 seeks with.
    static func seekDestination(from base: FileOffset, offset: FileOffset) throws -> FileOffset {
        let (destination, overflow) = base.addingReportingOverflow(offset)
        guard !overflow, destination <= FileOffset(Int64.max) else {
            throw SMBError.posix(
                code: EOVERFLOW,
                operation: "smb2_lseek",
                message: "Seek offset cannot be represented as Int64"
            )
        }
        return destination
    }

    /// Moves the current file offset and returns the resulting offset.
    static func seek(
        context: Context,
        file: FileHandle,
        offset: FileOffset,
        whence: Int32
    ) async throws -> FileOffset {
        try await perform(context: context) {
            try _seek(context: context, file: file, offset: offset, whence: whence)
        }
    }

    /// Deletes an item, which must be of the kind that `kind` says. A link is deleted itself, and not what it leads to.
    private static func _remove(context: Context, path: String, kind: CreateOptions, operation: String) throws {
        try runFollowingLinks(path: path) { path in
            let compound = try Compound(
                context: context,
                operation: operation,
                opening: OpenRequest(path: path, access: .delete, options: kind.union(.openReparsePoint))
            )
            // Asked for at the open instead, the deletion of a directory with something in it fails without a word.
            try compound.set(.file(.disposition), to: Data([1]))
            // The close is what deletes the item.
            try compound.close(isRequired: true)
            return (compound, {
            })
        }
    }

    private static func _unlink(context: Context, path: String) throws {
        let operation = "deleteFile"
        do {
            try _remove(context: context, path: path, kind: .nonDirectoryFile, operation: operation)
        }
        catch let error as SMBError where error.ntStatus == .fileIsADirectory {
            // A link to a directory is a directory too, for a Windows server.
            guard try _isLink(context: context, path: path) else { throw error }
            try _remove(context: context, path: path, kind: .directoryFile, operation: operation)
        }
    }

    /// Removes a file or link at a path.
    static func unlink(context: Context, path: String) async throws {
        try await perform(context: context) {
            try _unlink(context: context, path: path)
        }
    }

    // MARK: - Directory Operations

    private static func _removeDir(context: Context, path: String) throws {
        try _remove(context: context, path: path, kind: .directoryFile, operation: "deleteDirectory")
    }

    /// Removes an empty directory at a path.
    static func removeDir(context: Context, path: String) async throws {
        try await perform(context: context) {
            try _removeDir(context: context, path: path)
        }
    }

    private static func _makeDir(context: Context, path: String) throws {
        try runFollowingLinks(path: path, followsLastLink: false) { path in
            let compound = try Compound(
                context: context,
                operation: "createDirectory",
                opening: OpenRequest(
                    path: path,
                    access: .readAttributes,
                    disposition: .createNew,
                    options: .directoryFile
                )
            )
            try compound.close()
            return (compound, {
            })
        }
    }

    /// Creates a directory at a path.
    static func makeDir(context: Context, path: String) async throws {
        try await perform(context: context) {
            try _makeDir(context: context, path: path)
        }
    }

    // MARK: - File Statistics

    private final class QueryFileSizeState: PendingOperationState {
        var status: Int32 = SMB2_STATUS_SUCCESS
        var isFinished = false
        var size: FileSize?
    }

    private static let queryFileSizeCallback: smb2_command_cb = { rawContext, status, commandData, callbackData in
        guard let callbackData else { return }
        let state = Unmanaged<QueryFileSizeState>.fromOpaque(callbackData).takeUnretainedValue()
        if status == SMB2_STATUS_SUCCESS, let rawContext, let commandData {
            let reply = commandData.assumingMemoryBound(to: smb2_query_info_reply.self).pointee
            if let buffer = reply.output_buffer {
                defer { smb2_free_data(rawContext, buffer) }
                if reply.output_buffer_length >= 24 {
                    state.size = buffer.withMemoryRebound(to: smb2_file_standard_info.self, capacity: 1) {
                        $0.pointee.end_of_file
                    }
                }
            }
        }
        state.finish(status)
    }

    /// Queries the original handle's current size without requiring read-data or read-attributes access.
    private static func _fileSize(context: Context, file: FileHandle) throws -> FileSize {
        let operation = "smb2_query_info(FILE_STANDARD_INFORMATION)"
        let raw = try file.requireRaw()
        guard let fileID = smb2_get_file_id(raw) else {
            throw SMBError.fromBridge(context, operation: "smb2_get_file_id")
        }
        clearError(context: context)
        let state = QueryFileSizeState()
        let callbackData = Unmanaged.passRetained(state).toOpaque()
        defer { releaseWhenFinished(state, callbackData) }
        var request = smb2_query_info_request()
        request.info_type = UInt8(SMB2_0_INFO_FILE)
        request.file_info_class = UInt8(SMB2_FILE_STANDARD_INFORMATION)
        request.output_buffer_length = 24
        request.file_id = fileID.pointee
        guard let pdu = smb2_cmd_query_info_async(context.raw, &request, queryFileSizeCallback, callbackData) else {
            state.isFinished = true
            throw SMBError.fromBridge(context, operation: operation)
        }
        smb2_queue_pdu(context.raw, pdu)
        try serviceUntilFinished(context: context, state: state)
        if state.status != SMB2_STATUS_SUCCESS {
            throw SMBError.fromBridge(context, operation: operation, status: state.status)
        }
        guard let size = state.size else {
            throw SMBError.ntStatus(
                .invalidNetworkResponse,
                posixCode: nil,
                operation: operation,
                message: "Server returned no complete file standard information"
            )
        }
        return size
    }

    private final class StatusState: PendingOperationState {
        var status: Int32 = SMB2_STATUS_SUCCESS
        var isFinished = false
    }

    private static let statusCallback: smb2_command_cb = { _, status, _, callbackData in
        guard let callbackData else { return }
        Unmanaged<StatusState>.fromOpaque(callbackData).takeUnretainedValue().finish(status)
    }

    private static func performStatus(
        context: Context,
        operation: String,
        endsConnection: Bool = false,
        _ body: (smb2_command_cb, UnsafeMutableRawPointer) -> Int32
    ) throws {
        let state = StatusState()
        let callbackData = Unmanaged.passRetained(state).toOpaque()
        defer { releaseWhenFinished(state, callbackData) }
        let status = body(statusCallback, callbackData)
        guard status == 0 else {
            state.finish(status)
            throw SMBError.fromBridge(context, operation: operation, status: status)
        }
        try serviceUntilFinished(context: context, state: state, endsConnection: endsConnection)
        try check(state.status, context: context, operation: operation)
    }

    private static func _truncate(context: Context, path: String, length: FileSize) throws {
        try runFollowingLinks(path: path) { path in
            let compound = try Compound(
                context: context,
                operation: "truncateFile",
                opening: OpenRequest(
                    path: path,
                    access: .writeData,
                    sharing: [.read, .write],
                    options: .nonDirectoryFile
                )
            )
            var information = Data()
            information.appendLittleEndian(length)
            try compound.set(.file(.endOfFile), to: information)
            try compound.close()
            return (compound, {
            })
        }
    }

    /// Truncates a file at a path to a length in bytes.
    static func truncate(context: Context, path: String, length: FileSize) async throws {
        try await perform(context: context) {
            try _truncate(context: context, path: path, length: length)
        }
    }

    private static func _truncate(context: Context, file: FileHandle, length: FileSize) throws {
        let raw = try file.requireRaw()
        try performStatus(context: context, operation: "smb2_ftruncate") {
            smb2_ftruncate_async(context.raw, raw, length, $0, $1)
        }
    }

    /// Truncates an open file handle to a length in bytes.
    static func truncate(context: Context, file: FileHandle, length: FileSize) async throws {
        try await perform(context: context) {
            try _truncate(context: context, file: file, length: length)
        }
    }

    private static func _echo(context: Context) throws {
        try performStatus(context: context, operation: "smb2_echo") {
            smb2_echo_async(context.raw, $0, $1)
        }
    }

    /// Sends an SMB echo request to verify the connection is responsive.
    static func echo(context: Context) async throws {
        try await perform(context: context) {
            try _echo(context: context)
        }
    }

    /// Sends an SMB echo request, calling `onStart` on the context queue right before it is sent and `onFinish` there
    /// right after it ends, with its error or `nil`, so the caller can time the echo itself: not its wait behind
    /// earlier operations, nor the time the awaiting task takes to resume. Both must return quickly. Neither is called
    /// when the context is already destroyed.
    static func echo(
        context: Context,
        onStart: @escaping @Sendable () -> Void,
        onFinish: @escaping @Sendable (any Error?) -> Void
    ) async throws {
        try await perform(context: context) {
            onStart()
            do {
                try _echo(context: context)
            }
            catch {
                onFinish(error)
                throw error
            }
            onFinish(nil)
        }
    }

    // MARK: - Private Helpers

    /// Checks an SMB status code and throws if it indicates an error.
    @discardableResult static func check(
        _ status: Int32,
        context: Context,
        operation: String
    ) throws -> Int32 {
        guard status >= 0 else {
            throw SMBError.fromBridge(context, operation: operation, status: status)
        }
        return status
    }

    // MARK: - File Stats Helpers

    protocol PendingOperationState: AnyObject {
        var status: Int32 { get set }
        var isFinished: Bool { get set }
    }

    /// Services the context until `state` finishes.
    ///
    /// With a `cancellation`, the loop polls more often and withdraws the request with an SMB2 CANCEL when asked to; it
    /// still waits for the request's final reply, which callers check against ``RequestCancellation/reason``.
    ///
    /// With a `signal`, tripping it gives the request up, and the context with it: this throws `CancellationError`.
    ///
    /// Pass `endsConnection` for a request after which libsmb2 closes the connection itself. libsmb2 then reports that
    /// it cannot go on reading, which is no failure once the request has succeeded: the context is kept.
    static func serviceUntilFinished(
        context: Context,
        state: some PendingOperationState,
        cancellation: RequestCancellation? = nil,
        abandonedBy signal: CancellationSignal? = nil,
        endsConnection: Bool = false
    ) throws {
        let pollTimeoutMilliseconds = cancellation == nil && signal == nil
            ? 1000
            : RequestCancellation.pollIntervalMilliseconds
        do {
            while !state.isFinished {
                if signal?.isCancelled == true {
                    throw CancellationError()
                }
                try cancellation?.withdrawIfRequested(context: context)
                let revents = try waitForConnectionEvents(
                    context: context,
                    timeoutMilliseconds: pollTimeoutMilliseconds,
                    failureMessage: "poll failed while waiting for SMB2 operation"
                )
                if smb2_service(context.raw, revents) < 0 {
                    if endsConnection, state.isFinished, state.status == SMB2_STATUS_SUCCESS {
                        return
                    }
                    throw SMBError.fromBridge(context, operation: "smb2_service")
                }
            }
        }
        catch {
            // An unfinished C command can still hold its handle and buffers. Abort all callbacks before another
            // operation can close that handle or overwrite callback data that libsmb2 stores directly on it.
            _destroyContext(context: context)
            throw error
        }
    }

    /// The error thrown when a context has no connection to service.
    static func noConnectionError(operation: String) -> SMBError {
        .posix(code: ENOTCONN, operation: operation, message: "No connection exists")
    }

    /// Balances `Unmanaged.passRetained(state)` for a queued command once no callback can reference `state` any more.
    ///
    /// A queued PDU keeps its callback data until its last callback runs, which can happen after the caller stopped
    /// waiting — for example with `SMB2_STATUS_SHUTDOWN` when the context is destroyed after a network error. If the
    /// operation did not finish, `state` is deliberately leaked so that such a late callback never touches freed
    /// memory.
    static func releaseWhenFinished<State: PendingOperationState>(
        _ state: State,
        _ callbackData: UnsafeMutableRawPointer
    ) {
        guard state.isFinished else {
            return
        }
        Unmanaged<State>.fromOpaque(callbackData).release()
    }

    // MARK: - Server-Side Copy Helpers

    /// Per-request limits for FSCTL_SRV_COPYCHUNK, as advertised by the server in a SRV_COPYCHUNK_RESPONSE (MS-SMB2
    /// 2.2.32.1).
    fileprivate struct CopyChunkLimits {
        let maxChunkCount: UInt32
        let maxChunkLength: UInt32
        let maxTotalLength: UInt32
    }

    /// A single chunk in a server-side copy request.
    private struct CopyChunk {
        let sourceOffset: FileOffset
        let targetOffset: FileOffset
        let length: UInt32
    }

    private final class ResumeKeyState: PendingOperationState {
        var status: Int32 = SMB2_STATUS_SUCCESS
        var isFinished = false
        var resumeKey: smb2_srv_copychunk_resume_key?
    }

    private static let resumeKeyCallback: smb2_command_cb = { rawContext, status, commandData, callbackData in
        guard let callbackData else { return }
        let state = Unmanaged<ResumeKeyState>.fromOpaque(callbackData).takeUnretainedValue()
        if let rawContext, let commandData {
            if status == 0 {
                state.resumeKey = commandData.assumingMemoryBound(to: smb2_srv_copychunk_resume_key.self).pointee
            }
            smb2_free_data(rawContext, commandData)
        }
        state.finish(status)
    }

    private final class CopyChunkState: PendingOperationState {
        var status: Int32 = SMB2_STATUS_SUCCESS
        var isFinished = false
        var reply: smb2_srv_copychunk_reply?
    }

    private static let copyChunkCallback: smb2_command_cb = { rawContext, status, commandData, callbackData in
        guard let callbackData else { return }
        let state = Unmanaged<CopyChunkState>.fromOpaque(callbackData).takeUnretainedValue()
        if let rawContext, let commandData {
            state.reply = commandData.assumingMemoryBound(to: smb2_srv_copychunk_reply.self).pointee
            smb2_free_data(rawContext, commandData)
        }
        state.finish(status)
    }

    private static func _requestResumeKey(
        context: Context,
        sourceHandle: OpaquePointer
    ) throws -> smb2_srv_copychunk_resume_key {
        let state = ResumeKeyState()
        let callbackData = Unmanaged.passRetained(state).toOpaque()
        defer { releaseWhenFinished(state, callbackData) }
        let status = smb2_request_resume_key_async(context.raw, sourceHandle, resumeKeyCallback, callbackData)
        guard status == 0 else {
            state.finish(status)
            throw SMBError.fromBridge(context, operation: "smb2_request_resume_key", status: status)
        }
        try serviceUntilFinished(context: context, state: state)
        try check(state.status, context: context, operation: "smb2_request_resume_key")
        guard let resumeKey = state.resumeKey else {
            throw SMBError.unknown(operation: "smb2_request_resume_key", message: "Server returned no resume key")
        }
        return resumeKey
    }

    /// Sends one FSCTL_SRV_COPYCHUNK request containing `chunks`.
    ///
    /// - Returns: `nil` on success, or the server's advertised limits when it rejected the request with
    /// `STATUS_INVALID_PARAMETER` (MS-SMB2 3.3.5.15.6.1).
    private static func _copyChunks(
        context: Context,
        destinationHandle: OpaquePointer,
        resumeKey: smb2_srv_copychunk_resume_key,
        chunks: [CopyChunk]
    ) throws -> CopyChunkLimits? {
        clearError(context: context)
        var resumeKey = resumeKey
        var rawChunks = chunks.map {
            smb2_srv_copychunk(
                source_offset: $0.sourceOffset,
                target_offset: $0.targetOffset,
                length: $0.length,
                reserved: 0
            )
        }
        let state = CopyChunkState()
        let callbackData = Unmanaged.passRetained(state).toOpaque()
        defer { releaseWhenFinished(state, callbackData) }
        let status = rawChunks.withUnsafeMutableBufferPointer { buffer in
            smb2_copychunk_async(
                context.raw,
                UInt32(SMB2_FSCTL_SRV_COPYCHUNK),
                &resumeKey,
                destinationHandle,
                buffer.baseAddress,
                UInt32(buffer.count),
                copyChunkCallback,
                callbackData
            )
        }

        guard status == 0 else {
            state.finish(status)
            throw SMBError.fromBridge(context, operation: "smb2_copychunk", status: status)
        }
        try serviceUntilFinished(context: context, state: state)
        let reply = state.reply ?? smb2_srv_copychunk_reply()

        if state.status < 0,
           UInt32(bitPattern: smb2_get_nterror(context.raw)) == SMBStatus.invalidParameter.rawValue,
           reply.chunks_written > 0,
           reply.chunk_bytes_written > 0,
           reply.total_bytes_written > 0 {
            return CopyChunkLimits(
                maxChunkCount: reply.chunks_written,
                maxChunkLength: reply.chunk_bytes_written,
                maxTotalLength: reply.total_bytes_written
            )
        }

        try check(state.status, context: context, operation: "smb2_copychunk")
        let expectedLength = chunks.reduce(UInt64(0)) { $0 + UInt64($1.length) }
        guard UInt64(reply.total_bytes_written) == expectedLength,
              reply.chunks_written == UInt32(chunks.count) else {
            throw SMBError.unknown(
                operation: "smb2_copychunk",
                message: "Server returned an incomplete copy response"
            )
        }
        return nil
    }

    /// Splits the region starting at `offset` into as many chunks as one COPYCHUNK request allows under `limits`.
    private static func planCopyChunks(
        from offset: FileOffset,
        fileSize: FileSize,
        limits: CopyChunkLimits
    ) -> [CopyChunk] {
        var chunks: [CopyChunk] = []
        var position = offset
        var budget = UInt64(limits.maxTotalLength)
        // The advertised count is a maximum, so a smaller client cap is valid and prevents an untrusted server from
        // making us allocate billions of tiny chunks.
        let maximumChunkCount = Int(min(limits.maxChunkCount, 256))
        while position < fileSize, chunks.count < maximumChunkCount, budget > 0 {
            let length = min(UInt64(limits.maxChunkLength), fileSize - position, budget)
            chunks.append(CopyChunk(sourceOffset: position, targetOffset: position, length: UInt32(length)))
            position += length
            budget -= length
        }
        return chunks
    }

    /// A server-side copy in progress: the open handles, the server's resume key and how far the copy has got.
    ///
    /// Created by ``Bridge/beginServerSideCopy(context:sourcePath:destinationPath:destination:)`` and driven one
    /// COPYCHUNK request at a time, so the caller can report progress and check for cancellation between requests.
    /// Mutated only on the context's queue, through the `Bridge` functions that take it.
    final class ServerSideCopy: @unchecked Sendable {
        /// The size of the source file when the copy began.
        let fileSize: FileSize
        /// The bytes the server has copied so far.
        fileprivate(set) var copiedBytes: FileSize = 0
        fileprivate let destinationPath: String
        fileprivate let exclusiveDestination: Bool
        fileprivate var source: FileHandle?
        fileprivate var destination: FileHandle?
        fileprivate var resumeKey: smb2_srv_copychunk_resume_key?
        fileprivate var limits: CopyChunkLimits
        fileprivate var didAdoptServerLimits = false

        fileprivate init(
            fileSize: FileSize,
            destinationPath: String,
            exclusiveDestination: Bool,
            limits: CopyChunkLimits
        ) {
            self.fileSize = fileSize
            self.destinationPath = destinationPath
            self.exclusiveDestination = exclusiveDestination
            self.limits = limits
        }
    }

    private static func _beginServerSideCopy(
        context: Context,
        sourcePath: String,
        destinationPath: String,
        chunkSize: UInt32,
        destination: CopyDestination
    ) throws -> ServerSideCopy {
        let stat = try _fileStatistics(context: context, path: sourcePath)
        // A directory reports size 0, which the empty-file shortcut below would silently "copy" to an empty file.
        guard stat.type != .directory else {
            throw SMBFileTransferErrors.remotePathIsADirectory(path: sourcePath)
        }
        let fileSize = stat.size
        let destinationOptions = destination.openOptions
        // Start with one chunk sized to the negotiated max write size. If the server rejects that with its COPYCHUNK
        // limits, the first step adopts them once and retries the same region with batched chunks.
        let copy = ServerSideCopy(
            fileSize: fileSize,
            destinationPath: destinationPath,
            exclusiveDestination: destination == .createNew,
            limits: CopyChunkLimits(maxChunkCount: 1, maxChunkLength: chunkSize, maxTotalLength: chunkSize)
        )

        guard fileSize > 0 else {
            // Creating (or truncating) the destination is the whole copy.
            copy.destination = try _open(
                context: context,
                path: destinationPath,
                flags: .init(.writeOnly, options: destinationOptions)
            )
            return copy
        }

        let source = try _open(context: context, path: sourcePath)
        do {
            copy.resumeKey = try _requestResumeKey(
                context: context,
                sourceHandle: source.requireRaw()
            )
            // Until this open succeeds the destination is not ours: a failure here must not remove it.
            copy.destination = try _open(
                context: context,
                path: destinationPath,
                flags: .init(.readWrite, options: destinationOptions)
            )
        }
        catch {
            try? _close(context: context, file: source)
            throw error
        }
        copy.source = source
        return copy
    }

    /// Sends one COPYCHUNK request, retrying it once under the server's own limits if it rejects ours.
    private static func _copyNextChunks(context: Context, copy: ServerSideCopy) throws -> UInt64 {
        guard let destination = copy.destination,
              let resumeKey = copy.resumeKey,
              copy.copiedBytes < copy.fileSize else {
            return 0
        }
        while true {
            let chunks = planCopyChunks(from: copy.copiedBytes, fileSize: copy.fileSize, limits: copy.limits)
            if let serverLimits = try _copyChunks(
                context: context,
                destinationHandle: destination.requireRaw(),
                resumeKey: resumeKey,
                chunks: chunks
            ) {
                guard !copy.didAdoptServerLimits,
                      serverLimits.maxChunkCount > 0,
                      serverLimits.maxChunkLength > 0,
                      serverLimits.maxTotalLength > 0 else {
                    throw SMBError.unknown(
                        operation: "FSCTL_SRV_COPYCHUNK",
                        message: "Server rejected a copy request that honors its advertised limits"
                    )
                }
                copy.didAdoptServerLimits = true
                copy.limits = serverLimits
                continue
            }
            let written = chunks.reduce(0) { $0 + UInt64($1.length) }
            copy.copiedBytes += written
            return written
        }
    }

    private static func _finishServerSideCopy(context: Context, copy: ServerSideCopy) throws {
        // The source first, and without failing: the copy is complete, so a source that does not close cleanly must not
        // make the caller abandon (and remove) the destination.
        if let source = copy.source {
            try? _close(context: context, file: source)
        }
        if let destination = copy.destination {
            try _close(context: context, file: destination)
        }
    }

    private static func _abandonServerSideCopy(context: Context, copy: ServerSideCopy) {
        if let destination = copy.destination {
            try? _close(context: context, file: destination)
        }
        if let source = copy.source {
            try? _close(context: context, file: source)
        }
        // An exclusive creator owns its partial destination; an overwrite caller may have supplied an existing
        // destination, which must remain the caller's responsibility on failure.
        if copy.exclusiveDestination, context.isAlive {
            try? _unlink(context: context, path: copy.destinationPath)
        }
    }

    /// Opens a server-side copy: stats the source, opens it and asks the server for its resume key, then opens the
    /// destination as `destination` says. Nothing is copied until ``copyNextChunks(context:copy:)``. An empty source is
    /// not opened: creating or truncating the destination is the whole copy.
    ///
    /// The destination is opened last, so a source that cannot be copied (or a server without server-side copy) leaves
    /// it untouched, and so does a failure to open it. Once this returns, finish the copy with
    /// ``finishServerSideCopy(context:copy:)`` or give it up with ``abandonServerSideCopy(context:copy:)``, which
    /// removes a ``CopyDestination/createNew`` destination.
    static func beginServerSideCopy(
        context: Context,
        sourcePath: String,
        destinationPath: String,
        destination: CopyDestination
    ) async throws -> ServerSideCopy {
        try await perform(context: context) {
            try _beginServerSideCopy(
                context: context,
                sourcePath: sourcePath,
                destinationPath: destinationPath,
                chunkSize: max(smb2_get_max_write_size(context.raw), 1),
                destination: destination
            )
        }
    }

    /// Has the server copy the next piece of the file, as large as one COPYCHUNK request allows.
    ///
    /// - Returns: The bytes copied, or `0` once the whole file has been copied.
    static func copyNextChunks(context: Context, copy: ServerSideCopy) async throws -> UInt64 {
        try await perform(context: context) {
            try _copyNextChunks(context: context, copy: copy)
        }
    }

    /// Closes the copy's handles, which commits the destination.
    static func finishServerSideCopy(context: Context, copy: ServerSideCopy) async throws {
        try await perform(context: context) {
            try _finishServerSideCopy(context: context, copy: copy)
        }
    }

    /// Closes the copy's handles after a failure or cancellation and, for an exclusive destination, removes it. Never
    /// throws, so it can run in cleanup paths.
    static func abandonServerSideCopy(context: Context, copy: ServerSideCopy) async {
        try? await perform(context: context) {
            _abandonServerSideCopy(context: context, copy: copy)
        }
    }
}

extension Bridge.PendingOperationState {
    /// Records a command's status, keeping the first non-success status seen.
    func recordStatus(_ status: Int32) {
        if self.status == SMB2_STATUS_SUCCESS {
            self.status = status
        }
    }

    /// Records a command's status and marks the operation as finished.
    func finish(_ status: Int32) {
        recordStatus(status)
        isFinished = true
    }
}

// MARK: - String Extensions
