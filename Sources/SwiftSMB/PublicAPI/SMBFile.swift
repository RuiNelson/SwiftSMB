#if canImport(Android)
    import Android
#endif
import Dispatch
import Foundation

/// An open file handle on an SMB share.
///
/// Using a handle after its ``close()``, or after its client's, is an ``SMBMisuseError``: a debug build stops with an
/// assertion failure, and a release build throws it.
public final class SMBFile: SMBFileProtocol {
    /// Tells this file apart from any other.
    public let id = Foundation.UUID()

    /// The path used to open the file.
    public let path: String

    /// The named stream the file was opened on, or `nil` for its contents.
    public let stream: String?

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
    let flags: OpenFlags

    /// What others may do with the file while it is open.
    let sharing: Sharing

    /// The connection's cache attachment when the file was opened, kept until the file closes. See
    /// ``SMBClient/attachCache(_:)``.
    let cacheAttachment: SMBCacheAttachment?

    /// The file's registration in the attachment's ``OpenFileRegistry``, made before the server opened it.
    let registration: UInt64?

    /// Whether a write was attempted, so closing the file reports its final metadata to the cache.
    let protectedWroteToFile = Protected(false, label: "com.ruinelson.SwiftSMB.SMBFile.wroteToFile")

    /// Taken by what uses the current offset, so that concurrent calls each get their own part of the file.
    private let offsetTurns = Turns(label: "com.ruinelson.SwiftSMB.SMBFile.offsetTurns")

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
        stream: String? = nil,
        handle: Bridge.FileHandle,
        flags: OpenFlags = [.read],
        sharing: Sharing = [.read, .write],
        cacheAttachment: SMBCacheAttachment? = nil,
        registration: UInt64? = nil,
        opLockBreakState: SMBOpLockBreakState? = nil
    ) {
        self.connection = connection
        self.path = path
        self.stream = stream
        self.flags = flags
        self.sharing = sharing
        self.cacheAttachment = cacheAttachment
        self.registration = cacheAttachment == nil ? nil : registration
        self.opLockBreakState = opLockBreakState
        self.handle = handle
    }

    deinit {
        opLockBreakState?.finish()
        let handle = takeHandle()
        if let handle, let context = connection.currentLiveContext() {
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
    /// which version of the file the written blocks belong to. Calling this method more than once is allowed. Closing a
    /// handle whose client is already closed marks the handle closed and does nothing else.
    ///
    /// - Throws: ``SMBError`` if the server reports a close error.
    public func close() async throws {
        guard let handle = takeHandle() else { return }
        opLockBreakState?.finish()
        guard cacheAttachment != nil else {
            guard let context = connection.currentLiveContext() else { return }
            try await SMBMisuseScope.$assertsOnMisuse.withValue(false) {
                do {
                    try await Bridge.close(context: context, file: handle)
                }
                catch SMBMisuseError.clientUsedAfterClosing {
                    return
                }
            }
            return
        }
        try await closeReportingToCache(handle)
    }

    /// Reads up to `upTo` bytes from the file's current offset, and moves the offset past them.
    ///
    /// More than one block is requested at a time, so a long read doesn't wait a round trip for each. A file opened for
    /// reading while a cache was attached reads what the cache holds first, and only the rest from the server. A read
    /// that fails leaves the file's current offset where it was.
    ///
    /// Concurrent calls read one after the other, each from where the previous one ended.
    ///
    /// - Parameters:
    ///   - upTo: The maximum number of bytes to read. Must be greater than zero.
    ///   - blockSize: The preferred transfer block size, or `nil` for
    /// ``SMBClient/acceptedReadBlockSize``. Zero stops the process.
    /// - Returns: The bytes read, or `nil` at the end of the file.
    /// - Throws: ``SMBMisuseError``, ``SMBError``, or `CancellationError`.
    public func read(upTo: FileSize, blockSize: FileSize? = nil) async throws -> Data? {
        precondition(upTo > 0, "upTo must be greater than zero")
        if let blockSize {
            precondition(blockSize > 0, "blockSize must be greater than zero")
        }
        return try await readFromCurrentOffset(upTo: upTo, blockSize: blockSize)
    }

    /// Reads from the file's current offset to the end of the file.
    ///
    /// The whole result is held in memory: read large files in parts with ``read(upTo:blockSize:)``, which this method
    /// otherwise behaves like.
    ///
    /// - Parameter blockSize: The preferred transfer block size, or `nil` for
    /// ``SMBClient/acceptedReadBlockSize``. Zero stops the process.
    /// - Returns: The bytes read, or `nil` when already at the end of the file.
    /// - Throws: ``SMBMisuseError``, ``SMBError``, or `CancellationError`.
    public func readAll(blockSize: FileSize? = nil) async throws -> Data? {
        if let blockSize {
            precondition(blockSize > 0, "blockSize must be greater than zero")
        }
        return try await readFromCurrentOffset(upTo: nil, blockSize: blockSize)
    }

    /// Reads up to `upTo` bytes, or to the end of the file when `nil`, from the file's current offset.
    private func readFromCurrentOffset(upTo: FileSize?, blockSize: FileSize?) async throws -> Data? {
        try await connection.withOperation {
            let chunkSize = connection.clampedReadBlockSize(blockSize)
            let context = try connection.requireContext()
            let handle = try requireHandle()

            return try await offsetTurns.take {
                if consultsCache || upTo.map({ $0 > chunkSize }) ?? true {
                    let data = try await readAtPositionThroughCache(
                        upTo: upTo,
                        chunkSize: chunkSize,
                        context: context,
                        handle: handle
                    )
                    return data.isEmpty ? nil : data
                }

                let upTo = upTo ?? chunkSize
                var result = Data()
                while FileSize(result.count) < upTo {
                    try Task.checkCancellation()
                    let byteCount = upTo - FileSize(result.count)
                    let data = try await Bridge.read(context: context, file: handle, count: Int(clamping: byteCount))
                    guard !data.isEmpty else { break }
                    result.append(data)
                }

                return result.isEmpty ? nil : result
            }
        }
    }

    /// Reads bytes from the file, starting at an explicit offset.
    ///
    /// Unlike ``read(upTo:blockSize:)``, this method doesn't use or move the file's current offset, so concurrent tasks
    /// can read different ranges of the same handle without coordinating seeks. Like it, the method reads what an
    /// attached cache holds first.
    ///
    /// - Parameters:
    ///   - upTo: The maximum number of bytes to read. Must be greater than zero.
    ///   - offset: The absolute file offset at which reading starts.
    ///   - blockSize: The preferred transfer block size, or `nil` for
    /// ``SMBClient/acceptedReadBlockSize``. Zero stops the process.
    /// - Returns: The bytes read, fewer than `upTo` when the end of the file is reached, or `nil` when `offset` is at
    /// or past the end of the file.
    /// - Throws: ``SMBMisuseError``, ``SMBError``, or `CancellationError`.
    public func pread(
        upTo: FileSize,
        at offset: FileOffset,
        blockSize: FileSize? = nil
    ) async throws -> Data? {
        precondition(upTo > 0, "upTo must be greater than zero")
        if let blockSize {
            precondition(blockSize > 0, "blockSize must be greater than zero")
        }
        return try await connection.withOperation {
            let chunkSize = connection.clampedReadBlockSize(blockSize)
            let context = try connection.requireContext()
            let handle = try requireHandle()

            let data = try await readThroughCache(
                upTo: upTo,
                at: offset,
                chunkSize: chunkSize,
                context: context,
                handle: handle
            )
            return data.isEmpty ? nil : data
        }
    }

    /// Reads up to `upTo` bytes from the server starting at `offset`, in blocks of `chunkSize`, without moving the
    /// file's current offset. Requests several blocks at a time when it takes more than one.
    ///
    /// - Returns: The bytes read, shorter than `upTo` at the end of the file.
    func readFromServer(
        upTo: FileSize,
        at offset: FileOffset,
        chunkSize: FileSize,
        context: Bridge.Context,
        handle: Bridge.FileHandle
    ) async throws -> Data {
        guard upTo > chunkSize else {
            return try await readBlock(count: upTo, at: offset, context: context, handle: handle)
        }

        var result = Data()
        // The part a short answer left out, until it is known whether the file ends there.
        var missing: (offset: FileOffset, count: FileSize)?

        try await withOrderedBlocks(window: SMBBlockWindow(blockSize: chunkSize)) { index in
            let (start, overflow) = FileSize(index).multipliedReportingOverflow(by: chunkSize)
            let lastOffset = FileOffset(Int64.max)
            // The server judges the offset asked for, but blocks past the last one possible are not worth a request.
            guard !overflow, start < upTo, index == 0 || (start <= lastOffset && offset <= lastOffset - start) else {
                return FileBlock?.none
            }
            return FileBlock(offset: offset + start, count: min(chunkSize, upTo - start))
        } process: { block in
            let data = try await Bridge.read(
                context: context,
                file: handle,
                count: Int(clamping: block.count),
                offset: block.offset
            )
            return (block, data)
        } consume: { block, data in
            if let gap = missing {
                // Nothing after the short block either: that was the end of the file.
                guard !data.isEmpty else {
                    missing = nil
                    return false
                }
                missing = nil
                let rest = try await self.readBlock(count: gap.count, at: gap.offset, context: context, handle: handle)
                result.append(rest)
                guard FileSize(rest.count) == gap.count else { return false }
            }
            guard !data.isEmpty else { return false }
            result.append(data)
            if FileSize(data.count) < block.count {
                missing = (block.offset + FileOffset(data.count), block.count - FileSize(data.count))
            }
            return true
        }

        if let missing {
            try await result.append(readBlock(
                count: missing.count,
                at: missing.offset,
                context: context,
                handle: handle
            ))
        }
        return result
    }

    /// Part of the file, small enough for one request.
    private struct FileBlock: Sendable {
        let offset: FileOffset
        let count: FileSize
    }

    /// Reads one block from the server, asking again for what a short answer leaves out.
    ///
    /// - Returns: The bytes read, shorter than `count` at the end of the file.
    private func readBlock(
        count: FileSize,
        at offset: FileOffset,
        context: Bridge.Context,
        handle: Bridge.FileHandle
    ) async throws -> Data {
        var result = Data()
        while FileSize(result.count) < count {
            try Task.checkCancellation()
            let (position, overflow) = offset.addingReportingOverflow(FileOffset(result.count))
            guard !overflow else { break }
            let data = try await Bridge.read(
                context: context,
                file: handle,
                count: Int(clamping: count - FileSize(result.count)),
                offset: position
            )
            guard !data.isEmpty else { break }
            if result.isEmpty {
                result = data
            }
            else {
                result.append(data)
            }
        }
        return result
    }

    /// Writes `data` to the server starting at `offset`, in blocks of `chunkSize`, without moving the file's current
    /// offset. Sends several blocks at a time when it takes more than one, and returns only once none is in flight.
    ///
    /// - Parameter onAcknowledged: Called with the number of bytes the server acknowledged, counted from the start of
    /// `data`, each time it grows.
    private func writeToServer(
        _ data: Data,
        at offset: FileOffset,
        chunkSize: FileSize,
        context: Bridge.Context,
        handle: Bridge.FileHandle,
        onAcknowledged: (Int) -> Void
    ) async throws {
        let total = data.count
        // Smaller than the data, so it fits in an `Int`.
        let blockLength = Int(min(chunkSize, FileSize(max(total, 1))))
        var acknowledged = 0

        try await withOrderedBlocks(window: SMBBlockWindow(blockSize: chunkSize)) { index in
            let (start, overflow) = index.multipliedReportingOverflow(by: blockLength)
            return overflow || start >= total ? nil : start ..< start + min(blockLength, total - start)
        } process: { (block: Range<Int>) in
            var written = 0
            while written < block.count {
                try Task.checkCancellation()
                // Relative to startIndex: `data` may be a slice whose indices do not begin at zero.
                let start = data.startIndex + block.lowerBound + written
                let count = try await Bridge.write(
                    context: context,
                    file: handle,
                    data: data[start ..< data.startIndex + block.upperBound],
                    offset: offset + FileOffset(block.lowerBound + written)
                )
                guard count > 0 else { break }
                written += count
            }
            return (block, written)
        } consume: { block, written in
            acknowledged += written
            onAcknowledged(acknowledged)
            guard written == block.count else {
                throw SMBFileTransferErrors.shortWrite(expected: FileSize(total), actual: FileSize(acknowledged))
            }
            return true
        }
    }

    /// Writes bytes to the file.
    ///
    /// Data larger than the transfer block size is split into blocks, each sent once the server acknowledged
    /// the previous one. A write that fails, or whose task is cancelled, therefore leaves the start of `data`
    /// in the file with nothing missing before its last byte, and the current offset after the last block
    /// acknowledged. To have several blocks on their way at a time, which is faster over a distant connection,
    /// use ``pwrite(_:at:blockSize:)``, which gives no such guarantee.
    ///
    /// Concurrent calls write one after the other, each past the bytes of the previous one.
    ///
    /// - Parameters:
    ///   - data: The bytes to write.
    ///   - blockSize: The preferred transfer block size, or `nil` for
    /// ``SMBClient/acceptedWriteBlockSize``. Values above the server maximum are clamped. Zero stops the process.
    /// - Returns: The total number of bytes written.
    /// - Throws: ``SMBMisuseError``, ``SMBFileTransferErrors/shortWrite(expected:actual:)``, ``SMBError``, or
    /// `CancellationError`. Blocks written before cancellation stay written.
    @discardableResult
    public func write(
        _ data: Data,
        blockSize: FileSize? = nil
    ) async throws -> FileSize {
        if let blockSize {
            precondition(blockSize > 0, "blockSize must be greater than zero")
        }
        return try await connection.withOperation {
            let chunkSize = connection.clampedWriteBlockSize(blockSize)
            let context = try connection.requireContext()
            let handle = try requireHandle()
            try context.requireWritable(operation: "SMBFile.write")

            return try await offsetTurns.take {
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
                    // One block at a time, each after the server acknowledged the previous one, so a write that
                    // fails leaves no hole. Those of several blocks go to explicit offsets, where the timeout counts
                    // from the last progress.
                    let position: FileOffset? = if !appends, data.count > maxChunk {
                        try await Bridge.seek(context: context, file: handle, offset: 0, whence: SEEK_CUR)
                    }
                    else {
                        nil
                    }
                    if let position {
                        try Self.validateEnd(of: data, at: position, operation: "smb2_write")
                    }

                    while written < data.count {
                        try Task.checkCancellation()
                        let start = data.startIndex + written
                        let end = min(start + maxChunk, data.endIndex)
                        inFlight = end - start
                        let count = if let position {
                            try await Bridge.write(
                                context: context,
                                file: handle,
                                data: data[start ..< end],
                                offset: position + FileOffset(written)
                            )
                        }
                        else {
                            try await Bridge.write(
                                context: context,
                                file: handle,
                                data: data.subdata(in: start ..< end)
                            )
                        }
                        inFlight = 0
                        guard count > 0 else {
                            throw SMBFileTransferErrors.shortWrite(
                                expected: FileSize(data.count),
                                actual: FileSize(written)
                            )
                        }
                        written += count
                        if let position {
                            _ = try await Bridge.seek(
                                context: context,
                                file: handle,
                                offset: position + FileOffset(written),
                                whence: SEEK_SET
                            )
                        }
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
    }

    /// Writes bytes to the file, starting at an explicit offset.
    ///
    /// Unlike ``write(_:blockSize:)``, this method doesn't use or move the file's current offset, so concurrent tasks
    /// can write different ranges of the same handle without coordinating seeks. Writing past the end of the file
    /// extends it; the server fills the gap as its file system does, usually with zeros. The
    /// ``SMBFile/OpenFlags/append`` option doesn't apply: the bytes always go to `offset`.
    ///
    /// Writes in flight at the same time, from concurrent calls or the blocks of one, reach the file in any order:
    /// don't
    /// overlap the ranges of concurrent calls. After a write that failed, blocks may be missing before others that
    /// reached the file.
    ///
    /// - Parameters:
    ///   - data: The bytes to write.
    ///   - offset: The absolute file offset at which writing starts.
    ///   - blockSize: The preferred transfer block size, or `nil` for
    /// ``SMBClient/acceptedWriteBlockSize``. Values above the server maximum are clamped. Zero stops the process.
    /// - Returns: The total number of bytes written.
    /// - Throws: ``SMBMisuseError``, ``SMBFileTransferErrors/shortWrite(expected:actual:)``, ``SMBError``, or
    /// `CancellationError`. Blocks written before cancellation stay written.
    @discardableResult
    public func pwrite(
        _ data: Data,
        at offset: FileOffset,
        blockSize: FileSize? = nil
    ) async throws -> FileSize {
        if let blockSize {
            precondition(blockSize > 0, "blockSize must be greater than zero")
        }
        return try await connection.withOperation {
            let chunkSize = connection.clampedWriteBlockSize(blockSize)
            try Self.validateEnd(of: data, at: offset, operation: "smb2_pwrite")
            let context = try connection.requireContext()
            let handle = try requireHandle()
            try context.requireWritable(operation: "SMBFile.pwrite")
            let snapshot = changeSnapshot
            if !data.isEmpty {
                protectedWroteToFile.current = true
            }

            var written = 0
            do {
                try await writeToServer(
                    data,
                    at: offset,
                    chunkSize: chunkSize,
                    context: context,
                    handle: handle
                ) { written = $0 }
            }
            catch {
                // Any of the bytes not acknowledged may have reached the file.
                await reportWrite(
                    data,
                    at: offset,
                    appends: false,
                    acknowledged: written,
                    inFlight: data.count - written,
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

    private static func validateEnd(of data: Data, at offset: FileOffset, operation: String) throws {
        guard FileSize(data.count) <= FileOffset.max - offset else {
            throw SMBError.posix(
                code: POSIXErrorCode.EFBIG.rawValue,
                operation: operation,
                message: "Write would end past the largest representable file offset"
            )
        }
    }

    /// Moves the current file offset.
    ///
    /// The offset is added to `origin`, so it only moves forward from there. To move backwards, compute the position
    /// and seek to it from ``SMBFile/SeekOrigin/start``.
    ///
    /// - Parameters:
    ///   - offset: The number of bytes past `origin` to move to.
    ///   - origin: The origin from which `offset` is interpreted.
    /// - Returns: The resulting absolute file offset.
    /// - Throws: ``SMBMisuseError`` or ``SMBError``.
    @discardableResult
    public func seek(offset: FileOffset, from origin: SeekOrigin) async throws -> FileOffset {
        try await connection.withOperation {
            let context = try connection.requireContext()
            let handle = try requireHandle()
            return try await offsetTurns.take {
                try await Bridge.seek(context: context, file: handle, offset: offset, whence: origin.bridgeValue)
            }
        }
    }

    /// Flushes pending writes for the file.
    ///
    /// - Throws: ``SMBMisuseError`` or ``SMBError``.
    public func fsync() async throws {
        try await connection.withOperation {
            let context = try connection.requireContext()
            let handle = try requireHandle()
            try await Bridge.sync(context: context, file: handle)
        }
    }

    /// Truncates or extends the file to a size in bytes.
    ///
    /// - Parameter newSize: The size the file is given.
    /// - Throws: ``SMBMisuseError`` or ``SMBError``.
    public func truncate(toSize newSize: FileSize) async throws {
        try await changingContents(operation: "SMBFile.truncate") { context, handle in
            try await Bridge.truncate(context: context, file: handle, length: newSize)
        }
    }

    /// The metadata of the open file, as the server reports it.
    ///
    /// Each access asks the server.
    ///
    /// - Throws: ``SMBMisuseError`` or ``SMBError``.
    public var stat: SMBStat {
        get async throws {
            try await connection.withOperation {
                let context = try connection.requireContext()
                let handle = try requireHandle()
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
    /// - Throws: ``SMBMisuseError`` or ``SMBError``.
    public func unlock(range: Range<FileOffset>? = nil) async throws {
        try await connection.withOperation {
            let context = try connection.requireContext()
            let handle = try requireHandle()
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
    /// set a finite command timeout of your own before starting the keep-alive, or use non-blocking locks.
    ///
    /// - Parameters:
    ///   - mode: The lock mode, either ``SMBFile/LockMode/shared`` or ``SMBFile/LockMode/exclusive``.
    ///   - nonBlocking: When `true`, the operation fails immediately if the lock conflicts with an existing lock
    /// instead of waiting.
    ///   - range: The byte range to lock, or `nil` to lock the entire file.
    /// - Throws: ``SMBMisuseError``, ``SMBError`` (including ``SMBStatus/ioTimeout`` and ``SMBError/connectionClosed``
    /// when disconnected while waiting), or `CancellationError`.
    public func lock(_ mode: LockMode, nonBlocking: Bool, range: Range<FileOffset>? = nil) async throws {
        try await connection.withOperation {
            let context = try connection.requireContext()
            let handle = try requireHandle()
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
                .invalidLockRange("range must not be empty"),
                operation: "SMBFile.lock"
            )
        }
        return (range.lowerBound, range.upperBound - range.lowerBound)
    }

    /// Returns the live bridge handle or reports misuse if the file is closed.
    func requireHandle() throws -> Bridge.FileHandle {
        try protectedHandle.require(orMisuse: .fileUsedAfterClosing)
    }

    /// Takes ownership of the handle and marks the file closed.
    private func takeHandle() -> Bridge.FileHandle? {
        protectedHandle.take()
    }
}
