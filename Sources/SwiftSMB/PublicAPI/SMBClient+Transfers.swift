#if canImport(Android)
    import Android
#endif
import Foundation
import PathWorks
#if os(Windows)
    import WinSDK
#endif

public extension SMBClient {
    /// Downloads a remote file to a local file.
    ///
    /// The local file must not exist yet, unless `resume` or `overwrite` is `true`; its directory must exist.
    ///
    /// When `atomic` is `true` (the default), the download is written to a temporary file next to `localURL`, moved
    /// into place once complete. A download that fails or is stopped removes the temporary file and leaves an existing
    /// file at `localURL` untouched, so there is nothing to resume afterwards. When `atomic` is `false`, bytes are
    /// written directly to `localURL`, and a download that fails or is stopped leaves the partial file there, for a
    /// later call with `resume` to continue. Local disk writes happen on a background queue so they overlap the network
    /// reads.
    ///
    /// With `resume`, a file at `localURL` is taken for the start of the remote file, whatever its contents: the
    /// download continues from its current size. When there is none, `resume` changes nothing. An atomic download
    /// copies
    /// the existing bytes to the temporary file first.
    ///
    /// The transfer reads the size reported when it begins. Data appended later is excluded; if the source becomes
    /// shorter before those bytes have been read, the transfer fails instead of committing a partial download.
    ///
    /// - Parameters:
    ///   - remotePath: The remote file, relative to the share root.
    ///   - localURL: The local file URL to create.
    ///   - resume: Whether to continue an interrupted download to `localURL`. It prevails over `overwrite`.
    ///   - overwrite: Whether to replace an existing file at `localURL`.
    ///   - atomic: Whether to download through a temporary local file, moved into place once complete.
    ///   - maxBlockSize: The most bytes to read per step, or `nil` for the client's default. Values larger than the
    /// server's maximum read size are clamped.
    ///   - continuation: Called after each block. The download waits for it before reading the next block. Return
    /// `true` to continue, or `false` to stop.
    /// - Throws: ``SMBFileTransferErrors`` for a missing remote file, a remote directory, an existing local file, or a
    /// stop requested by `continuation`; `CancellationError` if the task is cancelled; otherwise ``SMBError`` or a
    /// local
    /// file error.
    func download(
        from remotePath: String,
        to localURL: URL,
        resume: Bool = false,
        overwrite: Bool = false,
        atomic: Bool = true,
        maxBlockSize: UInt64? = nil,
        continuation: @escaping SMBTransferProgress
    ) async throws {
        try await self.withOperation {
            let operation = SMBError.InvalidArgumentOperation.smbClientDownload
            let remote = try self.validatePath(remotePath, operation: operation)
            try Task.checkCancellation()
            let disk = LocalDiskWorker()

            let remoteSize = try await remoteSourceSize(on: self, at: remote, minimumSize: 0, operation: operation)
            let blockSize = try await acceptedReadBlockSize(transferBlockSize(maxBlockSize))

            let existingSize = try await disk.perform {
                try assertValidLocalDestination(localURL, operation: operation)
                return FileManager.default.fileExists(atPath: localURL.path)
                    ? try localFileSize(for: localURL, operation: operation)
                    : nil
            }
            let mode = if let existingSize, resume {
                TransferMode.resume(from: existingSize)
            }
            else {
                overwrite ? TransferMode.overwrite : .createNew
            }
            if mode == .createNew, existingSize != nil {
                throw SMBFileTransferErrors.localFileAlreadyExists(path: localURL.path)
            }
            let offset = mode.offset
            guard offset <= remoteSize else {
                throw SMBError.invalidArgument(cause: .remoteFileShorterThanResumeOffset, onOperation: operation)
            }
            if case .resume = mode, offset == remoteSize {
                return
            }

            let tempFile = atomic ? try await disk.perform {
                try createUniqueLocalTempFile(near: localURL, operation: operation)
            } : nil
            // Registered before anything else can fail, so the temporary file never outlives a failed download.
            defer {
                if let tempFile {
                    try? await disk.perform { try FileManager.default.removeItem(at: tempFile) }
                }
            }

            if let tempFile, offset > 0 {
                try await copyLocalPrefix(
                    from: localURL,
                    to: tempFile,
                    byteCount: offset,
                    operation: operation,
                    disk: disk
                )
            }
            let writer = try await disk.perform {
                if let tempFile {
                    return try BackgroundFileWriter(appendingTo: tempFile)
                }
                if mode == .createNew {
                    // Fails if the file appeared since it was checked.
                    try throwingLocalFileAlreadyExists(localURL) {
                        try Data().write(to: localURL, options: .withoutOverwriting)
                    }
                }
                return try BackgroundFileWriter(writingDirectlyTo: localURL, offset: offset, operation: operation)
            }
            defer { try? await writer.finish() }

            try await transferRemoteFileToWriter(
                on: self,
                remote: remote,
                writer: writer,
                startingOffset: offset,
                blockSize: blockSize,
                totalBytes: remoteSize - offset,
                operation: operation,
                continuation: continuation
            )

            try await writer.finish()
            try Task.checkCancellation()
            if let tempFile {
                try await disk.perform {
                    if mode == .createNew {
                        try throwingLocalFileAlreadyExists(localURL) {
                            try FileManager.default.moveItem(at: tempFile, to: localURL)
                        }
                    }
                    else {
                        try moveTempFile(tempFile, to: localURL)
                    }
                }
            }
        }
    }

    /// Uploads a local file to a remote file.
    ///
    /// The remote file must not exist yet, unless `resume` or `overwrite` is `true`.
    ///
    /// When `atomic` is `true` (the default), the upload is written to a temporary file in the destination's directory,
    /// renamed to `remotePath` once complete. An upload that fails or is stopped removes the temporary file and leaves
    /// an existing remote file untouched, so there is nothing to resume afterwards. When `atomic` is `false`, bytes are
    /// written directly to `remotePath`, and an upload that fails or is stopped can leave a partial file there, for a
    /// later call with `resume` to continue. Local disk reads happen on a background queue one block ahead, so they
    /// overlap the network writes.
    ///
    /// With `resume`, a file at `remotePath` is taken for the start of the local file, whatever its contents: the
    /// upload continues from its current size, which is asked of the server, not of an attached cache. When there is
    /// none, `resume` changes nothing. An atomic upload copies the existing bytes to the temporary file first, through
    /// this client.
    ///
    /// The transfer reads the local file's size when it begins, following symbolic links to their target. Data appended
    /// later is excluded; if the source becomes shorter before those bytes have been read, the transfer fails instead
    /// of committing a partial atomic upload.
    ///
    /// - Parameters:
    ///   - localURL: The local file URL to upload.
    ///   - remotePath: The remote file to create, relative to the share root.
    ///   - resume: Whether to continue an interrupted upload to `remotePath`. It prevails over `overwrite`.
    ///   - overwrite: Whether to replace an existing file at `remotePath`.
    ///   - atomic: Whether to upload through a temporary remote file, renamed into place once complete.
    ///   - makePath: Whether to create missing parent directories of `remotePath`. When `false`, a missing parent
    /// directory is an error. Directories created are not removed if the upload fails.
    ///   - maxBlockSize: The most bytes to write per step, or `nil` for the client's default. Values larger than the
    /// server's maximum write size are clamped.
    ///   - continuation: Called after each block. The upload waits for it before writing the next block. Return `true`
    /// to continue, or `false` to stop.
    /// - Throws: ``SMBFileTransferErrors`` for a missing local file, an existing remote file, a remote directory, or a
    /// stop requested by `continuation`; `CancellationError` if the task is cancelled; otherwise ``SMBError`` or a
    /// local
    /// file error.
    func upload(
        from localURL: URL,
        to remotePath: String,
        resume: Bool = false,
        overwrite: Bool = false,
        atomic: Bool = true,
        makePath: Bool = true,
        maxBlockSize: UInt64? = nil,
        continuation: @escaping SMBTransferProgress
    ) async throws {
        try await self.withOperation {
            let operation = SMBError.InvalidArgumentOperation.smbClientUpload
            let remote = try self.validatePath(remotePath, operation: operation)
            try Task.checkCancellation()
            let disk = LocalDiskWorker()
            let fileSize = try await disk.perform {
                guard FileManager.default.fileExists(atPath: localURL.path) else {
                    throw SMBFileTransferErrors.localFileNotFound
                }
                return try localFileSize(for: localURL, operation: operation)
            }

            let existingSize = resume
                ? try await existingRemoteFileSize(on: self, at: remote, operation: operation)
                : nil
            let mode = if let existingSize {
                TransferMode.resume(from: existingSize)
            }
            else {
                overwrite ? TransferMode.overwrite : .createNew
            }
            let offset = mode.offset
            guard offset <= fileSize else {
                throw SMBError.invalidArgument(cause: .offsetBeyondEndOfLocalFile, onOperation: operation)
            }
            if case .resume = mode, offset == fileSize {
                return
            }

            let blockSize = try await acceptedWriteBlockSize(transferBlockSize(maxBlockSize))

            try await uploadBlocks(
                on: self,
                to: remote,
                totalBytes: fileSize - offset,
                mode: mode,
                blockSize: blockSize,
                makePath: makePath,
                atomic: atomic,
                operation: operation,
                continuation: continuation
            ) {
                try await disk.perform {
                    try ReadAheadFileReader(reading: localURL, offset: offset, blockSize: blockSize)
                }
            }
        }
    }
}

// MARK: - Stream Transfers

public extension SMBClient {
    /// Uploads the contents of an input stream to a remote file.
    ///
    /// The upload reads `stream` from its current position until the end of the stream, or until it has read `length`
    /// bytes when you pass a length, and never reads past that point. If `stream` isn't open yet, the method opens it.
    /// The method never closes the stream, so you can keep reading from it afterwards; close it when you're done. Don't
    /// use the stream elsewhere while the upload is in progress. Stream reads happen on a background queue one block
    /// ahead, so they overlap the network writes.
    ///
    /// The remote file must not exist yet, unless `overwrite` is `true` or `startFromFileOffset` is greater than zero.
    /// `atomic` works as in ``upload(from:to:resume:overwrite:atomic:makePath:maxBlockSize:continuation:)``.
    ///
    /// To resume a partial upload, pass the number of bytes the remote file already holds as `startFromFileOffset`, and
    /// position the stream after them: the offset applies only to the remote file, which must contain at least that
    /// many bytes. An atomic upload copies those bytes to the temporary file first.
    ///
    /// Without a `length`, the size of the upload isn't known in advance, so `continuation` receives the number of
    /// bytes transferred so far as the total. With a `length`, a stream that ends before supplying that many bytes
    /// fails the upload instead of committing a partial file.
    ///
    /// After an upload that failed or was stopped, the stream may have been read past the last byte that reached the
    /// share.
    ///
    /// - Parameters:
    ///   - stream: The stream that supplies the bytes to upload.
    ///   - remotePath: The remote file to create, relative to the share root.
    ///   - length: The number of bytes to read from `stream`, or `nil` to read until the end of the stream.
    ///   - startFromFileOffset: Where in the remote file the upload begins.
    ///   - overwrite: Whether to replace an existing file at `remotePath`.
    ///   - atomic: Whether to upload through a temporary remote file, renamed into place once complete.
    ///   - makePath: Whether to create missing parent directories of `remotePath`.
    ///   - maxBlockSize: The most bytes to write per step, or `nil` for the client's default. Values larger than the
    /// server's maximum write size are clamped.
    ///   - continuation: Called after each block. The upload waits for it before writing the next block. Return `true`
    /// to continue, or `false` to stop.
    /// - Throws: ``SMBFileTransferErrors`` for an existing remote file, a remote directory, or a stop requested by
    /// `continuation`; `CancellationError` if the task is cancelled; ``SMBError`` if a remote operation fails, the
    /// remote file is shorter than `startFromFileOffset`, the stream is closed, or it ends before supplying `length`
    /// bytes; or the error that `stream` reports when reading from it fails.
    nonisolated(nonsending) func upload(
        from stream: InputStream,
        to remotePath: String,
        length: FileSize? = nil,
        startFromFileOffset: FileOffset = 0,
        overwrite: Bool = false,
        atomic: Bool = true,
        makePath: Bool = true,
        maxBlockSize: UInt64? = nil,
        continuation: @escaping SMBTransferProgress
    ) async throws {
        try await self.withOperation {
            let operation = SMBError.InvalidArgumentOperation.smbClientUpload
            let remote = try self.validatePath(remotePath, operation: operation)
            try Task.checkCancellation()
            let blockSize = try await acceptedWriteBlockSize(transferBlockSize(maxBlockSize))

            let reader = ReadAheadStreamReader(
                reading: stream,
                limit: length,
                blockSize: blockSize,
                operation: operation
            )
            try await reader.open()
            // The stream belongs to the caller, so no read-ahead may outlive the upload.
            defer { await reader.finish() }

            let mode: TransferMode = if startFromFileOffset > 0 {
                .resume(from: startFromFileOffset)
            }
            else {
                overwrite ? .overwrite : .createNew
            }
            try await uploadBlocks(
                on: self,
                to: remote,
                totalBytes: length,
                mode: mode,
                blockSize: blockSize,
                makePath: makePath,
                atomic: atomic,
                operation: operation,
                continuation: continuation
            ) { reader }
        }
    }

    /// Downloads a remote file into an output stream.
    ///
    /// The download writes the bytes of the remote file, starting at `startFromFileOffset`, to `stream`. If `stream`
    /// isn't open yet, the method opens it. The method never closes the stream, so afterwards you can keep writing to
    /// it, or read the data written to a memory stream; close it when you're done. Don't use the stream elsewhere while
    /// the download is in progress. Stream writes happen on a background queue so they overlap the network reads.
    ///
    /// Bytes reach `stream` as they arrive, so a download that fails or is stopped leaves the bytes written so far in
    /// the stream.
    ///
    /// The transfer reads the size reported when it begins. Data appended later is excluded; if the source becomes
    /// shorter before those bytes have been read, the transfer fails.
    ///
    /// - Parameters:
    ///   - remotePath: The remote file, relative to the share root.
    ///   - stream: The stream that receives the downloaded bytes.
    ///   - startFromFileOffset: Where in the remote file the download begins.
    ///   - maxBlockSize: The most bytes to read per step, or `nil` for the client's default. Values larger than the
    /// server's maximum read size are clamped.
    ///   - continuation: Called after each block. The download waits for it before reading the next block. Return
    /// `true` to continue, or `false` to stop.
    /// - Throws: ``SMBFileTransferErrors`` for a missing remote file, a remote directory, or a stop requested by
    /// `continuation`; `CancellationError` if the task is cancelled; ``SMBError`` if the remote file cannot be read or
    /// is shorter than `startFromFileOffset`, or the stream is closed; or the error that `stream` reports when writing
    /// to it fails.
    nonisolated(nonsending) func download(
        from remotePath: String,
        to stream: OutputStream,
        startFromFileOffset: FileOffset = 0,
        maxBlockSize: UInt64? = nil,
        continuation: @escaping SMBTransferProgress
    ) async throws {
        try await self.withOperation {
            let operation = SMBError.InvalidArgumentOperation.smbClientDownload
            let remote = try self.validatePath(remotePath, operation: operation)
            try Task.checkCancellation()

            let remoteSize = try await remoteSourceSize(
                on: self,
                at: remote,
                minimumSize: startFromFileOffset,
                operation: operation
            )
            let blockSize = try await acceptedReadBlockSize(transferBlockSize(maxBlockSize))

            let writer = BackgroundStreamWriter(writingTo: stream, operation: operation)
            try await writer.open()
            // The stream belongs to the caller, so no queued write may outlive the download.
            defer { try? await writer.finish() }

            try await transferRemoteFileToWriter(
                on: self,
                remote: remote,
                writer: writer,
                startingOffset: startFromFileOffset,
                blockSize: blockSize,
                totalBytes: remoteSize - startFromFileOffset,
                operation: operation,
                continuation: continuation
            )

            try await writer.finish()
            try Task.checkCancellation()
        }
    }
}

// MARK: - Upload Pipeline

/// What a transfer does with its destination.
private enum TransferMode: Equatable, Sendable {
    /// Creates the destination, and fails if it exists.
    case createNew
    /// Creates the destination, or replaces an existing one.
    case overwrite
    /// Keeps the first bytes of an existing destination, and continues after them.
    case resume(from: FileOffset)

    /// Where the transfer starts, in the source and in the destination.
    var offset: FileOffset {
        switch self {
        case .createNew, .overwrite: 0
        case let .resume(offset): offset
        }
    }
}

/// Uploads the blocks of the reader that `makeReader` creates once the destination is prepared, staging them through a
/// temporary remote file when `atomic` is `true`. When `totalBytes` is `nil`, the upload ends at the reader's first
/// empty block and reports the bytes transferred so far as the total.
private func uploadBlocks(
    on connection: SMBClient,
    to remote: String,
    totalBytes: FileSize?,
    mode: TransferMode,
    blockSize: Int,
    makePath: Bool,
    atomic: Bool,
    operation: SMBError.InvalidArgumentOperation,
    continuation: SMBTransferProgress,
    makeReader: () async throws -> some UploadBlockReader
) async throws {
    let offset = mode.offset
    try Task.checkCancellation()
    try await validateRemoteDestination(on: connection, at: remote, mode: mode, operation: operation)
    try await validateOrCreateRemoteParent(
        on: connection,
        for: remote,
        makePath: makePath,
        operation: operation
    )

    let target = atomic ? try await uniqueRemoteTemporaryPath(near: remote, on: connection) : remote
    let flags: SMBOpenFlags = switch mode {
    case .resume: [.write]
    case .createNew: [.write, .create, .exclusive]
    case .overwrite: atomic ? [.write, .create, .exclusive] : [.write, .create, .truncate]
    }

    // Cleanup owns only a temporary file successfully created by this transfer.
    var shouldRemoveRemoteTemp = false
    defer {
        if shouldRemoveRemoteTemp {
            try? await connection.deleteFile(path: target)
        }
    }

    if atomic, offset > 0 {
        try await copyRemotePrefix(
            on: connection,
            from: remote,
            to: target,
            byteCount: offset,
            blockSize: blockSize,
            operation: operation,
            onTargetCreated: { shouldRemoveRemoteTemp = true }
        )
    }

    let reader = try await makeReader()

    do {
        try await transferReaderToRemoteFile(
            on: connection,
            reader: reader,
            target: target,
            flags: flags,
            startingOffset: offset,
            totalBytes: totalBytes,
            operation: operation,
            onTargetOpened: { shouldRemoveRemoteTemp = atomic },
            continuation: continuation
        )
    }
    catch let error as SMBError where !atomic && mode == .createNew && error.isNameCollision {
        // The destination appeared after it was checked.
        throw SMBFileTransferErrors.remoteFileAlreadyExists(path: remote)
    }

    try Task.checkCancellation()

    if atomic {
        // Finish fallible metadata changes before replacing the destination.
        try await connection.changeAttributes(path: target) { $0.subtracting(.temporary) }
        try Task.checkCancellation()
        if mode == .createNew {
            do {
                // The server refuses to rename over an existing file.
                try await connection.rename(from: target, to: remote)
            }
            catch let error as SMBError where error.isNameCollision {
                throw SMBFileTransferErrors.remoteFileAlreadyExists(path: remote)
            }
        }
        else {
            try await commitAtomicUpload(from: target, to: remote, on: connection, operation: operation)
        }
        shouldRemoveRemoteTemp = false
    }
}

// MARK: - Transfer Engine

/// Produces upload blocks, reading ahead on its own queue. An empty block marks the end of the source.
private protocol UploadBlockReader: Sendable {
    func next() async throws -> Data
}

/// Consumes downloaded blocks, writing them on its own queue.
private protocol DownloadBlockWriter: Sendable {
    func append(_ data: Data) async throws
    func finish() async throws
}

/// Counts the bytes of one transfer and reports each block to its ``SMBTransferProgress`` callback.
private struct ProgressTracker {
    private(set) var transferred: FileSize = 0
    /// The bytes the transfer expects, or `nil` when the source length is unknown.
    private let totalBytes: FileSize?
    private var lastReport = DispatchTime.now()

    init(totalBytes: FileSize?) {
        self.totalBytes = totalBytes
    }

    /// The bytes still expected, or `nil` when the source length is unknown.
    var remaining: FileSize? {
        totalBytes.map { $0 - transferred }
    }

    /// Records a transferred block and reports it with the time since the previous report. Without a known length, the
    /// bytes transferred so far are reported as the total.
    ///
    /// - Throws: ``SMBFileTransferErrors/transferCancelled`` when `continuation` asked to stop.
    mutating func record(_ byteCount: Int, continuation: SMBTransferProgress) async throws {
        transferred += FileSize(byteCount)
        let now = DispatchTime.now()
        let elapsed = TimeInterval(now.uptimeNanoseconds - lastReport.uptimeNanoseconds) / 1_000_000_000
        lastReport = now
        guard await continuation(transferred, totalBytes ?? transferred, byteCount, elapsed) else {
            throw SMBFileTransferErrors.transferCancelled
        }
    }
}

/// Reads the remote file in server-sized blocks and hands each block to the background writer, so the local write of
/// one block overlaps the network read of the next. Reports progress after each block.
private func transferRemoteFileToWriter(
    on connection: SMBClient,
    remote: String,
    writer: some DownloadBlockWriter,
    startingOffset: FileOffset,
    blockSize: Int,
    totalBytes: FileSize,
    operation: SMBError.InvalidArgumentOperation,
    continuation: SMBTransferProgress
) async throws {
    let file = try await connection.openFile([.read], path: remote)
    defer { try? await file.close() }

    var remoteOffset = startingOffset
    var tracker = ProgressTracker(totalBytes: totalBytes)

    while tracker.transferred < totalBytes {
        try Task.checkCancellation()
        _ = try await file.seek(offset: signedTransferOffset(remoteOffset), from: .start)
        let requested = Int(min(FileSize(blockSize), totalBytes - tracker.transferred))
        let data = try await file.read(upTo: requested)
        guard !data.isEmpty else {
            throw unexpectedTransferEOF(operation: operation)
        }

        try await writer.append(data)
        remoteOffset += FileOffset(data.count)
        try await tracker.record(data.count, continuation: continuation)
    }
    try await file.close()
}

/// Writes blocks produced by the read-ahead reader to the remote file, so the local read of one block overlaps the
/// network write of the previous one. Each block may be split into multiple SMB writes when the server accepts only a
/// prefix. Reports progress after each SMB write. When `totalBytes` is `nil`, the transfer ends at the reader's first
/// empty block.
private func transferReaderToRemoteFile(
    on connection: SMBClient,
    reader: some UploadBlockReader,
    target: String,
    flags: SMBOpenFlags,
    startingOffset: FileOffset,
    totalBytes: FileSize?,
    operation: SMBError.InvalidArgumentOperation,
    onTargetOpened: () -> Void,
    continuation: SMBTransferProgress
) async throws {
    let file = try await connection.openFile(flags, path: target)
    onTargetOpened()
    defer { try? await file.close() }

    var remoteOffset = startingOffset
    var tracker = ProgressTracker(totalBytes: totalBytes)

    // Without a known length, `remaining` stays `nil` and only an empty block ends the loop.
    while tracker.remaining != 0 {
        try Task.checkCancellation()
        let data = try await reader.next()
        guard !data.isEmpty else {
            guard tracker.remaining == nil else {
                throw unexpectedTransferEOF(operation: operation)
            }
            break
        }
        let remaining = tracker.remaining ?? FileSize(data.count)
        let block = data.prefix(Int(min(FileSize(data.count), remaining)))

        try await writeEntireData(block, to: file, at: remoteOffset) { written in
            remoteOffset += FileOffset(written)
            try await tracker.record(written, continuation: continuation)
        }
    }
    try await file.close()
}

// MARK: - Local Disk Workers

/// Runs local file setup, metadata, commit, and cleanup off the Swift concurrency cooperative pool.
private final class LocalDiskWorker: Sendable {
    private let queue = DispatchQueue(label: "com.ruinelson.SwiftSMB.SMBClient.transfer.setup")

    func perform<Value: Sendable>(_ body: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try body() })
            }
        }
    }
}

/// Appends downloaded blocks to a local file on a dedicated serial queue so disk writes overlap network reads.
///
/// ``append(_:)`` waits for the previously queued block to reach disk before queuing the next one, bounding the
/// buffered data to two blocks. Callers suspend instead of blocking while they wait.
private final class BackgroundFileWriter: DownloadBlockWriter, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.ruinelson.SwiftSMB.SMBClient.downloadFile.disk")
    private let handle: FileHandle
    /// The first error raised by a queued write. Guarded by `queue`.
    private var pendingError: Swift.Error?
    /// Whether the handle has been closed. Guarded by `queue`.
    private var isFinished = false

    init(appendingTo url: URL) throws {
        handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
    }

    /// Opens `url` for writing in place, creating it if it does not exist. The file is truncated to `offset` bytes,
    /// discarding any stale data beyond a previous attempt's resume point, and the handle is positioned at `offset` so
    /// new data is appended from there.
    init(writingDirectlyTo url: URL, offset: UInt64, operation: SMBError.InvalidArgumentOperation) throws {
        if !FileManager.default.fileExists(atPath: url.path) {
            guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
                throw SMBError.posix(
                    code: POSIXErrorCode.EIO.rawValue,
                    operation: operation.description,
                    message: "Unable to create local file"
                )
            }
        }

        let handle = try FileHandle(forWritingTo: url)
        let existingSize = try handle.seekToEnd()
        guard existingSize >= offset else {
            try? handle.close()
            throw SMBError.invalidArgument(
                cause: .localFileShorterThanResumeOffset,
                onOperation: operation
            )
        }

        try handle.truncate(atOffset: offset)
        try handle.seek(toOffset: offset)
        self.handle = handle
    }

    deinit {
        // Queued writes retain `self`, so none are pending here.
        if !isFinished {
            let handle = handle
            queue.async { try? handle.close() }
        }
    }

    /// Queues a block for writing once the previously queued block is on disk. Throws when an earlier queued write
    /// failed.
    func append(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Swift.Error>) in
            queue.async {
                if let error = self.pendingError {
                    continuation.resume(throwing: error)
                    return
                }

                // Let the caller fetch the next block while this one is written.
                continuation.resume()
                do {
                    try self.handle.write(contentsOf: data)
                }
                catch {
                    self.pendingError = self.pendingError ?? error
                }
            }
        }
    }

    /// Waits for queued writes to complete and closes the file, throwing when any of them failed. Safe to call more
    /// than once.
    func finish() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Swift.Error>) in
            queue.async {
                continuation.resume(with: Result { try self.finishOnQueue() })
            }
        }
    }

    /// Closes the file once and reports the first write or close error. Must run on `queue`.
    private func finishOnQueue() throws {
        guard !isFinished else { return }
        isFinished = true
        do {
            try handle.close()
        }
        catch {
            pendingError = pendingError ?? error
        }
        if let error = pendingError {
            throw error
        }
    }
}

/// Reads upload blocks from a local file on a dedicated serial queue, one block ahead of the consumer, so disk reads
/// overlap network writes.
private final class ReadAheadFileReader: UploadBlockReader, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.ruinelson.SwiftSMB.SMBClient.uploadFile.disk")
    private let handle: FileHandle
    private let blockSize: Int
    /// The result of the most recent read-ahead. Guarded by `queue`.
    private var buffered: Result<Data, Swift.Error> = .success(Data())

    init(reading url: URL, offset: UInt64, blockSize: Int) throws {
        handle = try FileHandle(forReadingFrom: url)
        try handle.seek(toOffset: offset)
        self.blockSize = blockSize
        scheduleRead()
    }

    deinit {
        let handle = handle
        queue.async { try? handle.close() }
    }

    /// Returns the next block, scheduling the read of the following block before returning. An empty block signals
    /// end-of-file. Throws when the read-ahead failed.
    func next() async throws -> Data {
        let data = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Swift.Error>) in
            queue.async {
                continuation.resume(with: self.buffered)
            }
        }
        if !data.isEmpty {
            scheduleRead()
        }
        return data
    }

    private func scheduleRead() {
        queue.async {
            self.buffered = Result { try self.handle.read(upToCount: self.blockSize) ?? Data() }
        }
    }
}

// MARK: - Stream Workers

/// Reads upload blocks from a caller-supplied input stream on a dedicated serial queue, one block ahead of the
/// consumer, so stream reads overlap network writes. Nothing is read before the first block is requested, and nothing
/// past
/// `limit`. The stream belongs to the caller and is never closed.
private final class ReadAheadStreamReader: UploadBlockReader, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.ruinelson.SwiftSMB.SMBClient.streamToRemote.stream")
    private let stream: InputStream
    private let blockSize: Int
    private let operation: SMBError.InvalidArgumentOperation
    /// The bytes left to read before `limit`, or `nil` to read until the end of the stream. Guarded by `queue`.
    private var remaining: UInt64?
    /// The result of the most recent read-ahead, or `nil` until the first block is requested. Guarded by `queue`.
    private var buffered: Result<Data, Swift.Error>?

    init(reading stream: InputStream, limit: UInt64?, blockSize: Int, operation: SMBError.InvalidArgumentOperation) {
        self.stream = stream
        self.blockSize = blockSize
        self.operation = operation
        remaining = limit
    }

    /// Opens the stream if it isn't open yet. Throws when the stream is closed or has failed.
    func open() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Swift.Error>) in
            queue.async {
                continuation.resume(with: Result { try openStream(self.stream, operation: self.operation) })
            }
        }
    }

    /// Returns the next block, scheduling the read of the following block before returning. An empty block signals the
    /// end of the stream or of `limit`. Throws when reading from the stream failed.
    func next() async throws -> Data {
        let data = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Swift.Error>) in
            queue.async {
                continuation.resume(with: self.buffered ?? Result { try self.readBlock() })
            }
        }
        if !data.isEmpty {
            scheduleRead()
        }
        return data
    }

    /// Waits for a pending read-ahead, so the stream is no longer used once this returns.
    func finish() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                continuation.resume()
            }
        }
    }

    private func scheduleRead() {
        queue.async {
            self.buffered = Result { try self.readBlock() }
        }
    }

    /// Reads up to one block, stopping early only at `limit` or at the end of the stream. Must run on `queue`.
    private func readBlock() throws -> Data {
        let count = remaining.map { Int(min(UInt64(blockSize), $0)) } ?? blockSize
        var data = Data(count: count)
        var filled = 0
        while filled < count {
            let read = data.withUnsafeMutableBytes { buffer in
                stream.read(buffer.baseAddress!.assumingMemoryBound(to: UInt8.self) + filled, maxLength: count - filled)
            }
            guard read >= 0 else {
                throw streamFailure(stream, operation: operation, message: "Unable to read from the input stream")
            }
            guard read > 0 else { break }
            filled += read
        }
        data.count = filled
        remaining = remaining.map { $0 - UInt64(filled) }
        return data
    }
}

/// Writes downloaded blocks to a caller-supplied output stream on a dedicated serial queue so stream writes overlap
/// network reads.
///
/// ``append(_:)`` waits for the previously queued block to reach the stream before queuing the next one, bounding the
/// buffered data to two blocks. The stream belongs to the caller and is never closed.
private final class BackgroundStreamWriter: DownloadBlockWriter, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.ruinelson.SwiftSMB.SMBClient.streamFromRemote.stream")
    private let stream: OutputStream
    private let operation: SMBError.InvalidArgumentOperation
    /// The first error raised by a queued write. Guarded by `queue`.
    private var pendingError: Swift.Error?

    init(writingTo stream: OutputStream, operation: SMBError.InvalidArgumentOperation) {
        self.stream = stream
        self.operation = operation
    }

    /// Opens the stream if it isn't open yet. Throws when the stream is closed or has failed.
    func open() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Swift.Error>) in
            queue.async {
                continuation.resume(with: Result { try openStream(self.stream, operation: self.operation) })
            }
        }
    }

    /// Queues a block for writing once the previously queued block is in the stream. Throws when an earlier queued
    /// write failed.
    func append(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Swift.Error>) in
            queue.async {
                if let error = self.pendingError {
                    continuation.resume(throwing: error)
                    return
                }

                // Let the caller fetch the next block while this one is written.
                continuation.resume()
                do {
                    try self.write(data)
                }
                catch {
                    self.pendingError = self.pendingError ?? error
                }
            }
        }
    }

    /// Waits for queued writes to complete, throwing when any of them failed. Safe to call more than once.
    func finish() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Swift.Error>) in
            queue.async {
                if let error = self.pendingError {
                    continuation.resume(throwing: error)
                }
                else {
                    continuation.resume()
                }
            }
        }
    }

    /// Writes the whole block, continuing while the stream accepts only part of it. Must run on `queue`.
    private func write(_ data: Data) throws {
        try data.withUnsafeBytes { buffer in
            var written = 0
            while written < buffer.count {
                let count = stream.write(
                    buffer.baseAddress!.assumingMemoryBound(to: UInt8.self) + written,
                    maxLength: buffer.count - written
                )
                // Zero means that a fixed-capacity stream is full.
                guard count > 0 else {
                    throw streamFailure(stream, operation: operation, message: "Unable to write to the output stream")
                }
                written += count
            }
        }
    }
}

/// Opens a caller-supplied stream that isn't open yet, and rejects one that can no longer be used. Must run on the
/// queue that owns the stream.
private func openStream(_ stream: Stream, operation: SMBError.InvalidArgumentOperation) throws {
    if stream.streamStatus == .notOpen {
        stream.open()
    }
    switch stream.streamStatus {
    case .closed:
        throw SMBError.posix(
            code: POSIXErrorCode.EBADF.rawValue,
            operation: operation.description,
            message: "Stream is closed"
        )
    case .error:
        throw streamFailure(stream, operation: operation, message: "Unable to open the stream")
    default:
        return
    }
}

/// Returns the error a stream reports for a failed call, or a generic I/O error when it reports none.
private func streamFailure(
    _ stream: Stream,
    operation: SMBError.InvalidArgumentOperation,
    message: String
) -> Swift.Error {
    stream.streamError ?? SMBError.posix(
        code: POSIXErrorCode.EIO.rawValue,
        operation: operation.description,
        message: message
    )
}

// MARK: - Validation & Preparation

/// Checks the destination of an upload before anything is created on the server.
private func validateRemoteDestination(
    on connection: SMBClient,
    at path: String,
    mode: TransferMode,
    operation: SMBError.InvalidArgumentOperation
) async throws {
    if case let .resume(offset) = mode {
        try await validateRemoteFile(on: connection, at: path, minimumSize: offset, operation: operation)
        return
    }
    switch try await connection.itemExists(path: path) {
    case .false:
        return
    case .file, .link:
        guard mode == .overwrite else {
            throw SMBFileTransferErrors.remoteFileAlreadyExists(path: path)
        }
    case .directory:
        throw SMBFileTransferErrors.remotePathIsADirectory(path: path)
    case .other:
        throw SMBError.invalidArgument(cause: .remoteDestinationIsNotAFile, onOperation: operation)
    }
}

/// The size of the file an upload resumes, or `nil` if it does not exist. The server is asked, never the cache: a stale
/// size would corrupt the file.
private func existingRemoteFileSize(
    on connection: SMBClient,
    at path: String,
    operation: SMBError.InvalidArgumentOperation
) async throws -> FileSize? {
    let stat: SMBStat
    do {
        stat = try await SMBStat(Bridge.fileStatistics(context: connection.requireContext(), path: path))
    }
    catch let error as SMBError where error.isPathNotFound {
        return nil
    }
    guard stat.type != .directory else {
        throw SMBFileTransferErrors.remotePathIsADirectory(path: path)
    }
    guard stat.type == .file else {
        throw SMBError.invalidArgument(cause: .remotePathIsNotAFile, onOperation: operation)
    }
    return stat.size
}

/// The size of the file a download reads, which must be a regular file of at least `minimumSize` bytes.
private func remoteSourceSize(
    on connection: SMBClient,
    at path: String,
    minimumSize: FileSize,
    operation: SMBError.InvalidArgumentOperation
) async throws -> FileSize {
    switch try await connection.itemExists(path: path) {
    case .false:
        throw SMBFileTransferErrors.remoteFileNotFound(path: path)
    case .directory:
        throw SMBFileTransferErrors.remotePathIsADirectory(path: path)
    case .file, .link, .other:
        try await validateRemoteFile(
            on: connection,
            at: path,
            minimumSize: minimumSize,
            operation: operation
        ).size
    }
}

/// Runs `body`, which must not replace `url`, and reports a file already there as
/// ``SMBFileTransferErrors/localFileAlreadyExists(path:)``.
private func throwingLocalFileAlreadyExists(_ url: URL, _ body: () throws -> Void) throws {
    do {
        try body()
    }
    catch let error as CocoaError where error.code == .fileWriteFileExists {
        throw SMBFileTransferErrors.localFileAlreadyExists(path: url.path)
    }
}

/// Ensures the local destination URL is inside an existing directory and is not itself a directory.
private func assertValidLocalDestination(_ url: URL, operation: SMBError.InvalidArgumentOperation) throws {
    let parent = url.deletingLastPathComponent()
    var isDirectory = ObjCBool(false)

    guard FileManager.default.fileExists(atPath: parent.path, isDirectory: &isDirectory) else {
        throw SMBError.posix(
            code: POSIXErrorCode.ENOENT.rawValue,
            operation: operation.description,
            message: "Local parent directory does not exist"
        )
    }
    guard isDirectory.boolValue else {
        throw SMBError.posix(
            code: POSIXErrorCode.ENOTDIR.rawValue,
            operation: operation.description,
            message: "Local parent path is not a directory"
        )
    }

    if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
        throw SMBError.posix(
            code: POSIXErrorCode.EISDIR.rawValue,
            operation: operation.description,
            message: "Local destination is a directory"
        )
    }
}

/// Creates a uniquely-named temporary file in the same directory as `near`.
private func createUniqueLocalTempFile(near: URL, operation: SMBError.InvalidArgumentOperation) throws -> URL {
    let directory = near.deletingLastPathComponent()
    for _ in 0 ..< 100 {
        let candidate = directory.appendingPathComponent("SwiftSMB.\(Foundation.UUID().uuidString).tmp")
        if FileManager.default.createFile(atPath: candidate.path, contents: nil) {
            return candidate
        }
    }
    throw SMBError.unknown(
        operation: "SMBClient.uniqueTemporaryFileURL",
        message: "Unable to create a unique temporary file"
    )
}

/// Copies the first `byteCount` bytes from `source` into `destination`.
private func copyLocalPrefix(
    from source: URL,
    to destination: URL,
    byteCount: UInt64,
    operation: SMBError.InvalidArgumentOperation,
    disk: LocalDiskWorker
) async throws {
    let existingSize = try await disk.perform { try localFileSize(for: source, operation: operation) }
    guard existingSize >= byteCount else {
        throw SMBError.invalidArgument(
            cause: .localFileShorterThanResumeOffset,
            onOperation: operation
        )
    }

    let input = try await disk.perform { try ReadAheadFileReader(reading: source, offset: 0, blockSize: 1024 * 1024) }
    let output = try await disk.perform { try BackgroundFileWriter(appendingTo: destination) }
    defer { try? await output.finish() }

    var remaining = byteCount
    while remaining > 0 {
        try Task.checkCancellation()
        let data = try await input.next()
        guard !data.isEmpty else {
            throw SMBError.invalidArgument(
                cause: .localFileShorterThanResumeOffset,
                onOperation: operation
            )
        }
        let prefix = data.prefix(Int(min(remaining, UInt64(data.count))))
        try await output.append(prefix)
        remaining -= UInt64(prefix.count)
    }
    try await output.finish()
}

/// Starts the temporary remote file of an atomic resumed upload with the first `byteCount` bytes of `remote`.
private func copyRemotePrefix(
    on connection: SMBClient,
    from remote: String,
    to target: String,
    byteCount: FileSize,
    blockSize: Int,
    operation: SMBError.InvalidArgumentOperation,
    onTargetCreated: () -> Void
) async throws {
    let input = try await connection.openFile([.read], path: remote)
    defer { try? await input.close() }
    let output = try await connection.openFile([.write, .create, .exclusive], path: target)
    onTargetCreated()
    defer { try? await output.close() }

    try await connection.changeAttributes(path: target) { $0.union(.temporary) }

    var copied: UInt64 = 0
    while copied < byteCount {
        try Task.checkCancellation()
        let requested = Int(min(FileSize(blockSize), byteCount - copied))
        _ = try await input.seek(offset: signedTransferOffset(copied), from: .start)
        let data = try await input.read(upTo: requested)
        guard !data.isEmpty else {
            throw SMBError.invalidArgument(
                cause: .remoteFileShorterThanResumeOffset,
                onOperation: operation
            )
        }
        try await writeEntireData(data, to: output, at: copied)
        copied += UInt64(data.count)
    }
}

/// Writes a complete data buffer to a remote file, retrying internally if the server accepts only a prefix.
///
/// - Parameter onBlockWritten: Called after each SMB write with the number of bytes written. An error it throws
/// ends the writing.
private func writeEntireData(
    _ data: Data,
    to file: SMBFile,
    at baseOffset: FileOffset,
    onBlockWritten: (Int) async throws -> Void = { _ in }
) async throws {
    var dataOffset = 0
    var fileOffset = baseOffset
    while dataOffset < data.count {
        try Task.checkCancellation()
        _ = try await file.seek(offset: signedTransferOffset(fileOffset), from: .start)
        let written = try await file.write(data.subdata(in: dataOffset ..< data.count))
        guard written > 0 else {
            throw SMBError.unknown(
                operation: "smb2_write",
                message: "Write made no progress before all data was written"
            )
        }
        dataOffset += written
        fileOffset += UInt64(written)
        try await onBlockWritten(written)
    }
}

// MARK: - Atomic Commit

/// Renames the temporary upload file into place, preserving the old destination via a backup path when necessary.
private func commitAtomicUpload(
    from target: String,
    to remote: String,
    on connection: SMBClient,
    operation: SMBError.InvalidArgumentOperation
) async throws {
    let backup: String?
    switch try await connection.itemExists(path: remote) {
    case .false:
        backup = nil
    case .file, .link:
        let backupPath = try await uniqueRemoteTemporaryPath(near: remote, on: connection)
        try await connection.rename(from: remote, to: backupPath)
        backup = backupPath
    case .directory, .other:
        throw SMBError.invalidArgument(
            cause: .remoteDestinationIsNotAFile,
            onOperation: operation
        )
    }

    do {
        try await connection.rename(from: target, to: remote)
    }
    catch {
        if let backup {
            try? await connection.rename(from: backup, to: remote)
        }
        throw error
    }

    if let backup {
        try? await connection.deleteFile(path: backup)
    }
}

// MARK: - Server-Side Copy

/// Copies a remote file on the server in COPYCHUNK requests, reporting progress after each one.
///
/// Throws ``SMBFileTransferErrors/transferCancelled`` when `continuation` returned `false`. The destination was
/// validated by the caller's path rules;
/// this function checks that it can be created (or replaced) and tells the cache attached to `connection` about the
/// change.
///
/// Whether the destination exists is asked of the server, never of the cache, whose answer may be stale. A destination
/// that exists is replaced with `FILE_OVERWRITE` and a missing one is created with `FILE_CREATE`, so the copy never
/// creates a file it does not then own (and remove if it fails). A destination that appears or disappears between that
/// check and the open makes the open fail, and the copy checks again and opens it the other way.
func copyRemoteFile(
    on connection: SMBClient,
    from sourcePath: String,
    to destinationPath: String,
    overwrite: Bool,
    continuation: SMBTransferProgress
) async throws {
    let operation = SMBError.InvalidArgumentOperation.smbClientCopyFile
    let context = try connection.requireContext()

    // A copy that creates its destination removes it again if it fails or is stopped, whether or not it was asked to
    // overwrite. One that replaces an existing destination has already truncated it, so what it wrote so far stays.
    var exclusive = try await !copyDestinationExists(
        source: sourcePath,
        destination: destinationPath,
        overwrite: overwrite,
        context: context
    )

    // Reported like `reportingChange`, except that whether a failure may have removed the destination is only known
    // once the destination has been opened.
    let attachment = connection.cacheAttachment
    let ticket = attachment?.openFiles.beginChange()
    // Whether this copy created the destination, which a failure then removes. Until the open succeeds the file at the
    // destination (if any) is someone else's, and the cache must not hear that it was removed.
    var createdDestination = false
    do {
        var retries = 0
        let copy: Bridge.ServerSideCopy
        while true {
            do {
                copy = try await Bridge.beginServerSideCopy(
                    context: context,
                    sourcePath: sourcePath,
                    destinationPath: destinationPath,
                    destination: exclusive ? .createNew : .replaceExisting
                )
                createdDestination = exclusive
                break
            }
            catch let error as SMBError where exclusive && error.isNameCollision {
                // The destination appeared after the check.
                guard overwrite else {
                    throw SMBError.invalidArgument(cause: .remoteDestinationAlreadyExists, onOperation: operation)
                }
                guard retries < maximumCopyDestinationRetries else { throw error }
                retries += 1
                exclusive = try await !copyDestinationExists(
                    source: sourcePath,
                    destination: destinationPath,
                    overwrite: overwrite,
                    context: context
                )
            }
            catch let error as SMBError where !exclusive && error.isPathNotFound {
                // Either the destination disappeared after the check, or the source is missing.
                guard retries < maximumCopyDestinationRetries else { throw error }
                retries += 1
                let exists = try await copyDestinationExists(
                    source: sourcePath,
                    destination: destinationPath,
                    overwrite: overwrite,
                    context: context
                )
                guard !exists else { throw error }
                exclusive = true
            }
        }
        try await runServerSideCopy(copy, context: context, continuation: continuation)
    }
    catch {
        await connection.reportChange(
            at: [destinationPath],
            to: attachment,
            removing: createdDestination,
            since: ticket
        )
        throw error
    }
    await connection.reportChange(at: [destinationPath], to: attachment, removing: false, since: ticket)
}

/// How many times a copy opens its destination again after it appeared or disappeared since it was checked.
private let maximumCopyDestinationRetries = 3

/// Drives `copy` to its end, reporting progress after each COPYCHUNK request, and finishes it; abandons it if that
/// fails, the task is cancelled, or `continuation` returns `false`.
private func runServerSideCopy(
    _ copy: Bridge.ServerSideCopy,
    context: Bridge.Context,
    continuation: SMBTransferProgress
) async throws {
    var tracker = ProgressTracker(totalBytes: copy.fileSize)
    do {
        // Stop at the size, not at an empty step: a cancellation after the last request must not discard a complete
        // copy.
        while tracker.transferred < copy.fileSize {
            try Task.checkCancellation()
            let written = try await Bridge.copyNextChunks(context: context, copy: copy)
            try await tracker.record(Int(written), continuation: continuation)
        }
        try await Bridge.finishServerSideCopy(context: context, copy: copy)
    }
    catch {
        await Bridge.abandonServerSideCopy(context: context, copy: copy)
        throw error
    }
}

/// Asks the server whether `destination` exists and checks that the copy may go ahead.
///
/// - Returns: `true` if `destination` is an existing file that `overwrite` allows replacing, `false` if it does not
/// exist.
/// - Throws: `.remoteDestinationAlreadyExists` for an existing file when `overwrite` is `false`,
/// `.remoteDestinationIsNotAFile` for a directory or other node, and `.sourceAndDestinationAreTheSameFile` when
/// replacing would empty the source.
private func copyDestinationExists(
    source: String,
    destination: String,
    overwrite: Bool,
    context: Bridge.Context
) async throws -> Bool {
    let operation = SMBError.InvalidArgumentOperation.smbClientCopyFile
    let destinationStat: Bridge.Stat
    do {
        destinationStat = try await Bridge.fileStatistics(context: context, path: destination)
    }
    catch let error as SMBError where error.isPathNotFound {
        return false
    }

    switch destinationStat.type {
    case .file, .link:
        guard overwrite else {
            throw SMBError.invalidArgument(cause: .remoteDestinationAlreadyExists, onOperation: operation)
        }
        // Replacing truncates the destination first, which would empty the source if they are the same file.
        if try await isSameFile(source, destination, destinationStat: destinationStat, context: context) {
            throw SMBError.invalidArgument(cause: .sourceAndDestinationAreTheSameFile, onOperation: operation)
        }
        return true
    default:
        throw SMBError.invalidArgument(cause: .remoteDestinationIsNotAFile, onOperation: operation)
    }
}

/// Whether the source and an existing destination name the same file, so that truncating one would empty the other.
///
/// The paths are compared byte by byte (`String` equality would equate canonically equivalent spellings that are
/// different names). Otherwise the server's inodes decide, read straight from the server because a cache could answer
/// with a stale entry. When the server reports no inode (`0`), paths that differ in more than case or Unicode
/// normalization are different files; paths that differ only in that are different files only if the share stores both
/// spellings as entries of their own (a case-sensitive share), and otherwise count as the same file. A `stat` of the
/// source, or a listing, that fails throws: the copy must not go on unchecked.
private func isSameFile(
    _ source: String,
    _ destination: String,
    destinationStat: Bridge.Stat,
    context: Bridge.Context
) async throws -> Bool {
    if source.utf8.elementsEqual(destination.utf8) {
        return true
    }
    let sourceStat = try await Bridge.fileStatistics(context: context, path: source)
    if sourceStat.inode != 0, destinationStat.inode != 0 {
        return sourceStat.inode == destinationStat.inode
    }
    guard CachePath.equivalenceKey(source) == CachePath.equivalenceKey(destination) else {
        return false
    }
    return try await !directoryListsBothSpellings(source, destination, context: context)
}

/// Whether `source` and `destination`, which differ only in case or Unicode normalization, are entries of their own:
/// both in the same directory, spelled byte for byte alike, whose listing has an entry spelled exactly like each name.
///
/// A share that matches names regardless of case lists the file once, under one spelling, so at most one name matches.
/// Paths whose directories are spelled differently can't be told apart this way and return `false`.
private func directoryListsBothSpellings(
    _ source: String,
    _ destination: String,
    context: Bridge.Context
) async throws -> Bool {
    func split(_ path: String) -> (directory: Substring, name: Substring) {
        guard let slash = path.lastIndex(of: "/") else {
            return ("", path[...])
        }
        return (path[..<slash], path[path.index(after: slash)...])
    }
    let (sourceDirectory, sourceName) = split(source)
    let (destinationDirectory, destinationName) = split(destination)
    guard sourceDirectory.utf8.elementsEqual(destinationDirectory.utf8) else {
        return false
    }

    let directory = try await Bridge.openDir(context: context, path: String(sourceDirectory))
    var listsSource = false
    var listsDestination = false
    do {
        while !(listsSource && listsDestination),
              let entry = try await Bridge.readDir(context: context, directory: directory) {
            if entry.name.utf8.elementsEqual(sourceName.utf8) {
                listsSource = true
            }
            else if entry.name.utf8.elementsEqual(destinationName.utf8) {
                listsDestination = true
            }
        }
    }
    catch {
        try? await Bridge.closeDir(context: context, directory: directory)
        throw error
    }
    try? await Bridge.closeDir(context: context, directory: directory)
    return listsSource && listsDestination
}

private extension SMBError {
    /// Whether the server refused to create a file because it exists.
    var isNameCollision: Bool {
        switch self {
        case let .ntStatus(status, _, _, _):
            status == .objectNameCollision
        case let .posix(code, _, _):
            code == POSIXErrorCode.EEXIST.rawValue
        default:
            false
        }
    }
}

// MARK: - Block Size & Offsets

/// Validates a caller-preferred block size before the client clamps it to its server limit.
private func transferBlockSize(_ preferred: UInt64?) throws -> Int? {
    guard let preferred else {
        return nil
    }
    guard preferred > 0, preferred <= UInt64(Int.max) else {
        throw SMBError.invalidArgument(
            cause: .blockSizeMustBePositiveAndFitInInt,
            onOperation: .smbClientTransferBlockSize
        )
    }
    return Int(preferred)
}

/// Rejects an offset that the signed seek API cannot represent rather than trapping during integer conversion.
private func signedTransferOffset(_ offset: UInt64) throws -> Int64 {
    guard let offset = Int64(exactly: offset) else {
        throw SMBError.posix(
            code: POSIXErrorCode.EINVAL.rawValue,
            operation: "smb2_lseek",
            message: "Transfer offset must fit in Int64"
        )
    }
    return offset
}

/// An EOF before the advertised length must not commit an incomplete atomic transfer.
private func unexpectedTransferEOF(operation: SMBError.InvalidArgumentOperation) -> SMBError {
    .posix(
        code: POSIXErrorCode.EIO.rawValue,
        operation: operation.description,
        message: "Source ended before the expected transfer length"
    )
}

// MARK: - Remote Validation

/// Validates that a remote path exists, is a regular file, and is large enough for a resume offset.
@discardableResult
private func validateRemoteFile(
    on connection: SMBClient,
    at path: String,
    minimumSize: UInt64,
    operation: SMBError.InvalidArgumentOperation
) async throws -> SMBStat {
    let stat = try await connection.stat(path: path)
    guard stat.type == .file else {
        throw SMBError.invalidArgument(cause: .remotePathIsNotAFile, onOperation: operation)
    }
    guard stat.size >= minimumSize else {
        throw SMBError.invalidArgument(
            cause: .remoteFileShorterThanResumeOffset,
            onOperation: operation
        )
    }
    return stat
}

/// Validates or creates the parent directory for a remote destination path.
private func validateOrCreateRemoteParent(
    on connection: SMBClient,
    for path: String,
    makePath: Bool,
    operation: SMBError.InvalidArgumentOperation
) async throws {
    let parent = path.removingLastPathComponent
    guard !parent.isEmpty else { return }

    let existence = try await connection.itemExists(path: parent)
    switch existence {
    case .directory:
        return
    case .false:
        guard makePath else {
            throw SMBError.invalidArgument(
                cause: .remoteParentDirectoryDoesNotExist,
                onOperation: operation
            )
        }
        try await connection.createDirectory(path: parent, makePath: true)
    case .file, .link, .other:
        throw SMBError.invalidArgument(
            cause: .remoteParentPathIsNotADirectory,
            onOperation: operation
        )
    }
}

// MARK: - Local File Helpers

/// Returns the size of a local regular file.
private func localFileSize(for url: URL, operation: SMBError.InvalidArgumentOperation) throws -> UInt64 {
    let operationString = operation.description
    var isDirectory = ObjCBool(false)
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
        throw SMBError.posix(
            code: POSIXErrorCode.ENOENT.rawValue,
            operation: operationString,
            message: "Local file does not exist"
        )
    }
    guard !isDirectory.boolValue else {
        throw SMBError.posix(
            code: POSIXErrorCode.EISDIR.rawValue,
            operation: operationString,
            message: "Local path is a directory"
        )
    }

    let attributes = try FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
    guard attributes[.type] as? FileAttributeType == .typeRegular else {
        throw SMBError.posix(
            code: POSIXErrorCode.EINVAL.rawValue,
            operation: operationString,
            message: "Local source must be a regular file"
        )
    }
    if let size = attributes[.size] as? NSNumber {
        return size.uint64Value
    }
    if let size = attributes[.size] as? UInt64 {
        return size
    }
    if let size = attributes[.size] as? Int, size >= 0 {
        return .init(size)
    }

    throw SMBError.invalidArgument(cause: .unableToDetermineLocalFileSize, onOperation: operation)
}

/// Builds a temporary remote path that does not currently exist.
private func uniqueRemoteTemporaryPath(near remote: String, on connection: SMBClient) async throws -> String {
    for _ in 0 ..< 100 {
        let name = "partial-xfer.\(Foundation.UUID().uuidString).tmp"
        let directory = remote.removingLastPathComponent
        let candidate = directory.isEmpty ? name : directory.appendingPathComponent(name)
        if try await connection.itemExists(path: candidate) == .false {
            return candidate
        }
    }

    throw SMBError.unknown(
        operation: "SMBClient.uniqueRemoteTemporaryPath",
        message: "Unable to create a unique temporary remote path"
    )
}

/// Moves a completed temporary file into its final destination.
private func moveTempFile(_ temp: URL, to destination: URL) throws {
    if FileManager.default.fileExists(atPath: destination.path) {
        try replaceItem(at: destination, withItemAt: temp)
    }
    else {
        try FileManager.default.moveItem(at: temp, to: destination)
    }
}

/// Replaces `destination` with `temp` in one step.
private func replaceItem(at destination: URL, withItemAt temp: URL) throws {
    #if os(Windows)
        // Foundation has no `replaceItemAt` on Windows: it traps with "not yet implemented". `MoveFileExW` replaces an
        // existing file in one call, as the Foundation method does elsewhere.
        func windowsPath(_ url: URL) -> String {
            url.withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } ?? url.path }
        }
        let moved = windowsPath(temp).withCString(encodedAs: UTF16.self) { source in
            windowsPath(destination).withCString(encodedAs: UTF16.self) { target in
                MoveFileExW(source, target, DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_COPY_ALLOWED))
            }
        }
        guard moved else {
            throw CocoaError(
                .fileWriteUnknown,
                userInfo: [
                    NSFilePathErrorKey: destination.path,
                    NSUnderlyingErrorKey: NSError(domain: "Win32", code: Int(GetLastError())),
                ]
            )
        }
    #else
        _ = try FileManager.default.replaceItemAt(destination, withItemAt: temp)
    #endif
}
