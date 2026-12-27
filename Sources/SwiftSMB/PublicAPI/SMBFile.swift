#if canImport(Android)
    import Android
#endif
import Dispatch
import Foundation

/// An open file handle on an SMB share.
public final class SMBFile: SMBFileProtocol, CustomDebugStringConvertible {
    /// Tells this file apart from any other.
    public let id = Foundation.UUID()

    /// The path used to open the file.
    public let path: String

    let connection: SMBClient
    private let protectedHandle = ProtectedHandle<Bridge.FileHandle>(
        label: "com.ruinelson.SwiftSMB.SMBFile.handle"
    )

    /// The live bridge file handle, if the file is still open.
    private var handle: Bridge.FileHandle? {
        get {
            protectedHandle.current
        }
        set {
            protectedHandle.current = newValue
        }
    }

    /// The flags the file was opened with.
    let flags: SMBOpenFlags

    /// The connection's cache attachment when the file was opened, kept until the file closes. See
    /// ``SMBClient/attachCache(_:)``.
    let cacheAttachment: SMBCacheAttachment?

    /// The file's registration in the attachment's ``OpenFileRegistry``, made before the server opened it.
    let registration: UInt64?

    /// Whether a write was attempted, so closing the file reports its final metadata to the cache.
    let protectedWroteToFile = Protected(false, label: "com.ruinelson.SwiftSMB.SMBFile.wroteToFile")

    /// The breaks of the oplock or lease the file was opened with, or `nil` if it was opened without one.
    let opLockBreakState: SMBOpLockBreakState?

    /// Creates a public file wrapper around an open bridge handle.
    ///
    /// - Parameters:
    ///   - cacheAttachment: The connection's cache attachment when the file was opened.
    ///   - registration: The file's registration with the attachment's ``OpenFileRegistry``.
    init(
        connection: SMBClient,
        path: String,
        handle: Bridge.FileHandle,
        flags: SMBOpenFlags = [.read],
        cacheAttachment: SMBCacheAttachment? = nil,
        registration: UInt64? = nil,
        opLockBreakState: SMBOpLockBreakState? = nil
    ) {
        self.connection = connection
        self.path = path
        self.flags = flags
        self.cacheAttachment = cacheAttachment
        self.registration = cacheAttachment == nil ? nil : registration
        self.opLockBreakState = opLockBreakState
        self.handle = handle
    }

    deinit {
        opLockBreakState?.finish()
        let handle = takeHandle()
        if let handle, let context = try? connection.requireContext() {
            Bridge.closeInBackground(context: context, file: handle)
        }
        if handle != nil {
            abandonCacheReportsInBackground()
        }
    }

    /// A Boolean value indicating whether the file handle is closed, or its client is.
    public var closed: Bool {
        handle == nil || connection.closed
    }

    /// Closes the file handle.
    ///
    /// A file written while it used a cache stats itself before closing, one more round trip, so the cache learns
    /// which version of the file the written blocks belong to. Calling this method more than once is allowed.
    ///
    /// - Throws: ``SMBError`` if the server reports a close error.
    public func close() async throws {
        guard let handle = takeHandle() else { return }
        opLockBreakState?.finish()
        guard cacheAttachment != nil else {
            let context = try connection.requireContext()
            try await Bridge.close(context: context, file: handle)
            return
        }
        try await closeReportingToCache(handle)
    }
    
    /// Reads up to `upTo` bytes from the file's current offset, and moves the offset past them.
    ///
    /// A file opened for reading while a cache was attached reads what the cache holds first, and only the rest
    /// from the server. A read that fails then leaves the file's current offset where it was.
    ///
    /// - Parameters:
    ///   - upTo: The maximum number of bytes to read.
    ///   - transferChunkSize: The preferred transfer block size, or `nil` to use the server's maximum read size.
    /// - Returns: The bytes read. An empty value indicates end of file.
    /// - Throws: ``SMBError`` if the read fails, or `CancellationError` if the task is cancelled between chunks.
    public func read(upTo: FileSize, transferChunkSize: FileSize? = nil) async throws -> Data {
        guard upTo > 0 else {
            return try await connection.withOperation { Data() }
        }
        return try await readFromCurrentOffset(upTo: upTo, transferChunkSize: transferChunkSize)
    }

    /// Reads from the file's current offset to the end of the file.
    ///
    /// The whole result is held in memory: read large files in parts with ``read(upTo:transferChunkSize:)``, which
    /// this method otherwise behaves like.
    ///
    /// - Parameter transferChunkSize: The preferred transfer block size, or `nil` to use the server's maximum read
    /// size.
    /// - Returns: The bytes read, empty at the end of the file.
    /// - Throws: ``SMBError`` if the read fails, or `CancellationError` if the task is cancelled between chunks.
    public func readAll(transferChunkSize: FileSize? = nil) async throws -> Data {
        try await readFromCurrentOffset(upTo: nil, transferChunkSize: transferChunkSize)
    }

    /// Reads up to `upTo` bytes, or to the end of the file when `nil`, from the file's current offset.
    private func readFromCurrentOffset(upTo: FileSize?, transferChunkSize: FileSize?) async throws -> Data {
        try await connection.withOperation {
            // Clamps to the server maximum and rejects non-positive sizes.
            let chunkSize = try await connection.acceptedReadBlockSize(transferChunkSize ?? .max)
            let context = try connection.requireContext()
            let handle = try requireHandle(operation: .smb2Read)

            if consultsCache {
                return try await readAtPositionThroughCache(
                    upTo: upTo,
                    chunkSize: chunkSize,
                    context: context,
                    handle: handle
                )
            }

            var result = Data()
            while upTo.map({ FileSize(result.count) < $0 }) ?? true {
                try Task.checkCancellation()
                let byteCount = upTo.map { min($0 - FileSize(result.count), chunkSize) } ?? chunkSize
                let data = try await Bridge.read(context: context, file: handle, count: Int(clamping: byteCount))
                guard !data.isEmpty else { break }
                result.append(data)
            }

            return result
        }
    }

    /// Reads bytes from the file, starting at an explicit offset.
    ///
    /// Unlike ``read(upTo:transferChunkSize:)``, this method doesn't use or move the file's current offset, so
    /// concurrent tasks can read different ranges of the same handle without coordinating seeks. Like it, the
    /// method reads what an attached cache holds first.
    ///
    /// - Parameters:
    ///   - upTo: The maximum number of bytes to read.
    ///   - offset: The absolute file offset at which reading starts.
    ///   - transferChunkSize: The preferred transfer block size, or `nil` to use the server's maximum read size.
    /// - Returns: The bytes read. The value is shorter than `upTo` when the end of the file is reached, and empty
    /// when `offset` is at or past the end of the file.
    /// - Throws: ``SMBError`` if the read fails, or `CancellationError` if the task is cancelled between chunks.
    public func pread(
        upTo: FileSize,
        at offset: FileOffset,
        transferChunkSize: FileSize? = nil
    ) async throws -> Data {
        try await connection.withOperation {
            guard upTo > 0 else {
                return Data()
            }

            // Clamps to the server maximum and rejects non-positive sizes.
            let chunkSize = try await connection
                .acceptedReadBlockSize(transferChunkSize ?? .max)
            let context = try connection.requireContext()
            let handle = try requireHandle(operation: .smb2Pread)

            return try await readThroughCache(
                upTo: upTo,
                at: offset,
                chunkSize: chunkSize,
                context: context,
                handle: handle
            )
        }
    }

    /// Reads up to `upTo` bytes from the server starting at `offset`, in blocks of `chunkSize`, without moving the
    /// file's current offset.
    ///
    /// - Returns: The bytes read, shorter than `upTo` at the end of the file.
    func readFromServer(
        upTo: FileSize,
        at offset: FileOffset,
        chunkSize: FileSize,
        context: Bridge.Context,
        handle: Bridge.FileHandle
    ) async throws -> Data {
        var result = Data()
        var remaining = upTo
        var position = offset

        while remaining > 0 {
            try Task.checkCancellation()
            let byteCount = min(remaining, chunkSize)
            let data = try await Bridge.read(
                context: context,
                file: handle,
                count: Int(clamping: byteCount),
                offset: position
            )
            guard !data.isEmpty else { break }
            result.append(data)
            remaining -= FileSize(data.count)
            let (next, overflow) = position.addingReportingOverflow(FileOffset(data.count))
            guard !overflow else { break }
            position = next
        }

        return result
    }

    /// Writes bytes to the file.
    ///
    /// Data larger than the transfer chunk size is automatically split into accepted block sizes.
    ///
    /// - Parameters:
    ///   - data: The bytes to write.
    ///   - transferChunkSize: The preferred transfer block size, or `nil` to use the server's maximum write size.
    /// Values above the server maximum are clamped.
    /// - Returns: The total number of bytes written.
    /// - Throws: ``SMBError`` if the write fails or no progress is made, or `CancellationError` if the task is
    /// cancelled between chunks. Chunks written before cancellation stay written.
    @discardableResult
    public func write(
        _ data: Data,
        transferChunkSize: FileSize? = nil
    ) async throws -> FileSize {
        try await connection.withOperation {
            let maxWriteSize = try await connection.maxWriteSize
            // The server accepts at most `maxWriteSize` bytes per write, so a larger chunk would only be copied
            // again, minus the accepted prefix, on every iteration.
            let chunkSize = min(transferChunkSize ?? maxWriteSize, maxWriteSize)
            guard chunkSize > 0 else {
                throw SMBError.invalidArgument(
                    cause: .blockSizeMustBeGreaterThanZero,
                    onOperation: .smb2Write
                )
            }
            let context = try connection.requireContext()
            let handle = try requireHandle(operation: .smb2Write)

            // The server decides where appended bytes land, so only other writes need the position they start at.
            let appends = flags.contains(.append)
            let cacheOffset: FileOffset? = if cacheAttachment != nil, !appends {
                try await Bridge.seek(context: context, file: handle, offset: 0, whence: SEEK_CUR)
            }
            else {
                nil
            }
            let snapshot = changeSnapshot
            if !data.isEmpty {
                protectedWroteToFile.current = true
            }

            // Index relative to startIndex: `data` may be a slice whose indices do not begin at zero.
            let maxChunk = Int(min(chunkSize, FileSize(data.count)))
            var written = 0
            // Bytes handed to a write call that has not returned, which may reach the file if it fails.
            var inFlight = 0

            do {
                while written < data.count {
                    try Task.checkCancellation()
                    let start = data.startIndex + written
                    let end = min(start + maxChunk, data.endIndex)
                    inFlight = end - start
                    let count = try await Bridge.write(
                        context: context,
                        file: handle,
                        data: data.subdata(in: start ..< end)
                    )
                    inFlight = 0
                    guard count > 0 else {
                        throw SMBError.unknown(
                            operation: "smb2_write",
                            message: "Write made no progress before all data was written"
                        )
                    }
                    written += count
                }
            }
            catch {
                await reportWrite(
                    data,
                    at: cacheOffset,
                    appends: appends,
                    acknowledged: written,
                    inFlight: inFlight,
                    since: snapshot
                )
                throw error
            }

            await reportWrite(
                data,
                at: cacheOffset,
                appends: appends,
                acknowledged: written,
                inFlight: 0,
                since: snapshot
            )
            return FileSize(written)
        }
    }

    /// Writes bytes to the file, starting at an explicit offset.
    ///
    /// Unlike ``write(_:transferChunkSize:)``, this method doesn't use or move the file's current offset, so
    /// concurrent tasks can write different ranges of the same handle without coordinating seeks. Writing past the
    /// end of the file extends it; the server fills the gap as its file system does, usually with zeros. The
    /// ``SMBOpenFlags/append`` option doesn't apply: the bytes always go to `offset`.
    ///
    /// - Parameters:
    ///   - data: The bytes to write.
    ///   - offset: The absolute file offset at which writing starts.
    ///   - transferChunkSize: The preferred transfer block size, or `nil` to use the server's maximum write size.
    /// Values above the server maximum are clamped.
    /// - Returns: The total number of bytes written.
    /// - Throws: ``SMBError`` if the write fails, makes no progress, or would end past the largest representable
    /// offset, or `CancellationError` if the task is cancelled between chunks. Chunks written before cancellation
    /// stay written.
    @discardableResult
    public func pwrite(
        _ data: Data,
        at offset: FileOffset,
        transferChunkSize: FileSize? = nil
    ) async throws -> FileSize {
        try await connection.withOperation {
            let maxWriteSize = try await connection.maxWriteSize
            let chunkSize = min(transferChunkSize ?? maxWriteSize, maxWriteSize)
            guard chunkSize > 0 else {
                throw SMBError.invalidArgument(
                    cause: .blockSizeMustBeGreaterThanZero,
                    onOperation: .smb2Pwrite
                )
            }
            guard FileSize(data.count) <= FileOffset.max - offset else {
                throw SMBError.posix(
                    code: POSIXErrorCode.EFBIG.rawValue,
                    operation: "smb2_pwrite",
                    message: "Write would end past the largest representable file offset"
                )
            }
            let context = try connection.requireContext()
            let handle = try requireHandle(operation: .smb2Pwrite)
            let snapshot = changeSnapshot
            if !data.isEmpty {
                protectedWroteToFile.current = true
            }

            // Index relative to startIndex: `data` may be a slice whose indices do not begin at zero.
            let maxChunk = Int(min(chunkSize, FileSize(data.count)))
            var written = 0
            // Bytes handed to a write call that has not returned, which may reach the file if it fails.
            var inFlight = 0

            do {
                while written < data.count {
                    try Task.checkCancellation()
                    let start = data.startIndex + written
                    let end = min(start + maxChunk, data.endIndex)
                    inFlight = end - start
                    let count = try await Bridge.write(
                        context: context,
                        file: handle,
                        data: data.subdata(in: start ..< end),
                        offset: offset + FileOffset(written)
                    )
                    inFlight = 0
                    guard count > 0 else {
                        throw SMBError.unknown(
                            operation: "smb2_pwrite",
                            message: "Write made no progress before all data was written"
                        )
                    }
                    written += count
                }
            }
            catch {
                await reportWrite(
                    data,
                    at: offset,
                    appends: false,
                    acknowledged: written,
                    inFlight: inFlight,
                    since: snapshot
                )
                throw error
            }

            await reportWrite(
                data,
                at: offset,
                appends: false,
                acknowledged: written,
                inFlight: 0,
                since: snapshot
            )
            return FileSize(written)
        }
    }

    /// Moves the current file offset.
    ///
    /// The offset is added to `origin`, so it only moves forward from there. To move backwards, compute the position
    /// and seek to it from ``SMBSeekOrigin/start``.
    ///
    /// - Parameters:
    ///   - offset: The number of bytes past `origin` to move to.
    ///   - origin: The origin from which `offset` is interpreted.
    /// - Returns: The resulting absolute file offset.
    /// - Throws: ``SMBError`` if seeking fails.
    @discardableResult
    public func seek(offset: FileOffset, from origin: SMBSeekOrigin) async throws -> FileOffset {
        try await connection.withOperation {
            let context = try connection.requireContext()
            let handle = try requireHandle(operation: .smb2Lseek)
            return try await Bridge.seek(context: context, file: handle, offset: offset, whence: origin.bridgeValue)
        }
    }

    /// Flushes pending writes for the file.
    ///
    /// - Throws: ``SMBError`` if the sync operation fails.
    public func fsync() async throws {
        try await connection.withOperation {
            let context = try connection.requireContext()
            let handle = try requireHandle(operation: .smb2Fsync)
            try await Bridge.sync(context: context, file: handle)
        }
    }

    /// Truncates or extends the file to a size in bytes.
    ///
    /// - Parameter newSize: The size the file is given.
    /// - Throws: ``SMBError`` if truncation fails.
    public func truncate(toSize newSize: FileSize) async throws {
        try await connection.withOperation {
            let context = try connection.requireContext()
            let handle = try requireHandle(operation: .smb2Ftruncate)
            do {
                try await Bridge.truncate(context: context, file: handle, length: newSize)
            }
            catch {
                // The truncation may have reached the server anyway.
                await reportContentsChange()
                throw error
            }
            await reportContentsChange()
        }
    }

    /// The metadata of the open file, as the server reports it.
    ///
    /// Each access asks the server.
    ///
    /// - Throws: ``SMBError`` if metadata cannot be read.
    public var stat: SMBStat {
        get async throws {
            try await connection.withOperation {
                let context = try connection.requireContext()
                let handle = try requireHandle(operation: .smb2Fstat)
                return try await statReportingToCache(context: context, handle: handle)
            }
        }
    }

    /// Releases a byte-range lock previously acquired on the file.
    ///
    /// The unlock range must match the lock range exactly. Sub-ranges cannot be unlocked independently.
    ///
    /// - Parameter range: The byte range to unlock, or `nil` to unlock the entire file (matching a lock acquired
    /// without a range).
    /// - Throws: ``SMBError`` if the file is closed or the server reports an error.
    public func unlock(range: Range<FileOffset>? = nil) async throws {
        try await connection.withOperation {
            let context = try connection.requireContext()
            let handle = try requireHandle(operation: .smb2Flock)
            let (offset, length) = try Self.validateLockRange(range)
            try await Bridge.unlock(context: context, file: handle, offset: offset, length: length)
        }
    }

    /// Acquires a byte-range lock on the file.
    ///
    /// When `range` is `nil`, the lock covers the whole file. Only one mode can be specified at a time—shared and
    /// exclusive are mutually exclusive.
    ///
    /// A blocking lock (`nonBlocking: false`) waits until the conflicting lock is released, and other operations on
    /// the connection wait behind it. The server is asked to withdraw the request when the task is cancelled, when
    /// the connection's command timeout expires, or when the connection is disconnected, so the lock is never
    /// granted after this method has thrown. If the server grants the lock before the request is withdrawn, the
    /// lock is held and this method returns normally.
    ///
    /// While ``SMBClient/startKeepAlive(_:)`` runs on a connection that had no command timeout, the keep-alive
    /// imposes one (1 s with the default configuration), so a blocking lock that would otherwise wait indefinitely
    /// fails with ``SMBStatus/ioTimeout`` once it expires. To wait for locks on a connection with a keep-alive,
    /// set a command timeout of your own, greater than zero and long enough, before starting the keep-alive, or use
    /// non-blocking locks.
    ///
    /// - Parameters:
    ///   - mode: The lock mode, either ``SMBLockMode/shared`` or ``SMBLockMode/exclusive``.
    ///   - nonBlocking: When `true`, the operation fails immediately if the lock conflicts with an existing lock
    /// instead of waiting.
    ///   - range: The byte range to lock, or `nil` to lock the entire file.
    /// - Throws: ``SMBError`` if the file is closed, the lock range is invalid, the lock conflicts with an
    /// existing lock, the command timeout expires (``SMBStatus/ioTimeout``), the connection is disconnected
    /// while waiting (``SMBError/operationRequestedAfterConnectionClosed``), or the server reports an error.
    /// `CancellationError` if the task is cancelled while waiting.
    public func lock(_ mode: SMBLockMode, nonBlocking: Bool, range: Range<FileOffset>? = nil) async throws {
        try await connection.withOperation {
            let context = try connection.requireContext()
            let handle = try requireHandle(operation: .smb2Flock)
            var flags: Bridge.LockFlags = switch mode {
            case .shared:
                .shared
            case .exclusive:
                .exclusive
            }
            if nonBlocking {
                flags = Bridge.LockFlags(rawValue: flags.rawValue | Bridge.LockFlags.failImmediately.rawValue)
            }
            let (offset, length) = try Self.validateLockRange(range)
            try await Bridge.lock(context: context, file: handle, flags: flags, offset: offset, length: length)
        }
    }

    private static func validateLockRange(_ range: Range<FileOffset>?) throws
    -> (offset: FileOffset, length: FileSize) {
        guard let range else {
            return (0, FileSize.max)
        }
        guard !range.isEmpty else {
            throw SMBError.invalidArgument(
                cause: .invalidLockRange("range must not be empty"),
                onOperation: .smb2Flock
            )
        }
        return (range.lowerBound, range.upperBound - range.lowerBound)
    }

    /// Returns the live bridge handle or throws if the file is closed.
    func requireHandle(operation: SMBError.InvalidArgumentOperation) throws -> Bridge.FileHandle {
        try protectedHandle.require {
            .invalidArgument(cause: .fileAlreadyClosed, onOperation: operation)
        }
    }

    /// Takes ownership of the handle and marks the file closed.
    private func takeHandle() -> Bridge.FileHandle? {
        protectedHandle.take()
    }

    public var debugDescription: String {
        "SMBFile(path: \(path), closed: \(closed))"
    }
}
