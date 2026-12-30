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
    /// A symbolic link at `localURL` counts as an existing file, also when it leads nowhere. An atomic download
    /// replaces the link itself and leaves its target alone; one with `atomic` set to `false` writes to the target,
    /// creating it if needed. When it can't be created, such as in a missing directory, the link is replaced as in an
    /// atomic download. A link to a directory is refused.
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
    ///   - bufferSize: The most bytes to read per step, or `nil` for the client's default. Values larger than the
    /// server's maximum read size are clamped. Zero or values exceeding `Int.max` stop the process.
    ///   - continuation: Called after each block, in order, while later blocks may already be on their way. Return
    /// `true` to continue, or `false` to stop.
    /// - Throws: ``SMBFileTransferErrors`` for a missing remote file, a remote directory, an existing local file, a
    /// short read, or a stop requested by `continuation`; `CancellationError` if the task is cancelled;
    /// ``SMBMisuseError/clientUsedAfterClosing``; otherwise ``SMBError`` or a local file error.
    func download(
        from remotePath: String,
        to localURL: URL,
        resume: Bool = false,
        overwrite: Bool = false,
        atomic: Bool = true,
        bufferSize: FileSize? = nil,
        continuation: @escaping TransferProgress
    ) async throws {
        precondition(localURL.isFileURL, "localURL must be a file URL")
        validateTransferBufferSize(bufferSize)
        try await self.withOperation {
            let operation = "SMBClient.download"
            let remote = try self.validatePath(remotePath, operation: operation)
            try Task.checkCancellation()
            let disk = LocalDiskWorker()

            let remoteSize = try await remoteSourceSize(on: self, at: remote, minimumSize: 0, operation: operation)
            let blockSize = clampedReadBlockSize(bufferSize)

            let (existingSize, isDanglingLink): (FileSize?, Bool) = try await disk.perform {
                try assertValidLocalDestination(localURL, operation: operation)
                return FileManager.default.fileExists(atPath: localURL.path)
                    ? try (localFileSize(for: localURL, operation: operation), false)
                    : (nil, isLocalLink(localURL))
            }
            let mode = if let existingSize, resume {
                TransferMode.resume(from: existingSize)
            }
            else {
                overwrite ? TransferMode.overwrite : .createNew
            }
            if mode == .createNew, existingSize != nil || isDanglingLink {
                throw SMBFileTransferErrors.localFileAlreadyExists(path: localURL.path)
            }
            let offset = mode.offset
            guard offset <= remoteSize else {
                throw SMBError.invalidArgument(.remoteFileShorterThanResumeOffset, operation: operation)
            }
            if case .resume = mode, offset == remoteSize {
                return
            }

            let tempFile: URL? = try await disk.perform {
                // A link whose target can't be created is replaced, but only once the download is complete.
                let writesDirectly = !atomic && (!isDanglingLink || createTarget(ofDanglingLink: localURL))
                return writesDirectly ? nil : try createUniqueLocalTempFile(near: localURL, operation: operation)
            }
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
    /// renamed to `remotePath` once complete. An upload that fails or is stopped leaves an existing remote file
    /// untouched and removes the temporary file, unless the connection was lost or closed with ``close()``, so there is
    /// nothing to resume afterwards. The rename replaces an existing
    /// file in one step, so other clients always find one there; only when the server refuses that, usually because the
    /// file is open, is it moved out of the way first, and missing for a moment. When `atomic` is `false`, bytes are
    /// written directly to `remotePath`, and an upload that fails or is stopped can leave a partial file there, for a
    /// later call with `resume` to continue. Local disk reads happen on a background queue one block ahead, so they
    /// overlap the network writes.
    ///
    /// An atomic upload has several blocks on their way at a time. One with `atomic` set to `false` sends each block
    /// only after the server acknowledged the previous one, which is slower over a distant connection: that way the
    /// size of a partial file always tells how much of it there is.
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
    ///   - bufferSize: The most bytes to write per step, or `nil` for the client's default. Values larger than the
    /// server's maximum write size are clamped. Zero or values exceeding `Int.max` stop the process.
    ///   - continuation: Called after each block, in order, while later blocks may already be on their way. Return
    /// `true` to continue, or `false` to stop.
    /// - Throws: ``SMBFileTransferErrors`` for a missing local file, an existing remote file, a remote directory, a
    /// short read/write, or a stop requested by `continuation`; `CancellationError` if the task is cancelled;
    /// ``SMBMisuseError/clientUsedAfterClosing``; otherwise ``SMBError`` or a local file error.
    func upload(
        from localURL: URL,
        to remotePath: String,
        resume: Bool = false,
        overwrite: Bool = false,
        atomic: Bool = true,
        makePath: Bool = true,
        bufferSize: FileSize? = nil,
        continuation: @escaping TransferProgress
    ) async throws {
        precondition(localURL.isFileURL, "localURL must be a file URL")
        validateTransferBufferSize(bufferSize)
        try await self.withOperation {
            let operation = "SMBClient.upload"
            let remote = try self.validatePath(remotePath, operation: operation)
            try Task.checkCancellation()
            try requireContext().requireWritable(operation: operation)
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
                throw SMBError.invalidArgument(.offsetBeyondEndOfLocalFile, operation: operation)
            }
            if case .resume = mode, offset == fileSize {
                return
            }

            let blockSize = clampedWriteBlockSize(bufferSize)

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
    /// `atomic` works as in ``upload(from:to:resume:overwrite:atomic:makePath:bufferSize:continuation:)``.
    ///
    /// To resume a partial upload, pass the number of bytes the remote file already holds as `startFromFileOffset`, and
    /// position the stream after them: the offset applies only to the remote file, which must contain at least that
    /// many bytes. Anything the remote file holds past the offset is discarded: an atomic upload copies only the bytes
    /// before it to the temporary file, and one with `atomic` set to `false` truncates the remote file to the offset
    /// before it writes, so those bytes are lost even if the upload then fails or is stopped.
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
    ///   - bufferSize: The most bytes to write per step, or `nil` for the client's default. Values larger than the
    /// server's maximum write size are clamped. Zero or values exceeding `Int.max` stop the process.
    ///   - continuation: Called after each block, in order, while later blocks may already be on their way. Return
    /// `true` to continue, or `false` to stop.
    /// - Throws: ``SMBFileTransferErrors`` for an existing remote file, a remote directory, a short read/write, or a
    /// stop requested by `continuation`; `CancellationError` if the task is cancelled;
    /// ``SMBMisuseError/clientUsedAfterClosing``; ``SMBError`` if a remote operation fails, the remote file is shorter
    /// than `startFromFileOffset`, or the stream is closed; or the error that `stream` reports when reading from it
    /// fails.
    nonisolated(nonsending) func upload(
        from stream: InputStream,
        to remotePath: String,
        length: FileSize? = nil,
        startFromFileOffset: FileOffset = 0,
        overwrite: Bool = false,
        atomic: Bool = true,
        makePath: Bool = true,
        bufferSize: FileSize? = nil,
        continuation: @escaping TransferProgress
    ) async throws {
        validateTransferBufferSize(bufferSize)
        try await self.withOperation {
            let operation = "SMBClient.upload"
            let remote = try self.validatePath(remotePath, operation: operation)
            try Task.checkCancellation()
            // Before anything is read from the stream.
            try requireContext().requireWritable(operation: operation)
            let blockSize = clampedWriteBlockSize(bufferSize)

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
    ///   - bufferSize: The most bytes to read per step, or `nil` for the client's default. Values larger than the
    /// server's maximum read size are clamped. Zero or values exceeding `Int.max` stop the process.
    ///   - continuation: Called after each block, in order, while later blocks may already be on their way. Return
    /// `true` to continue, or `false` to stop.
    /// - Throws: ``SMBFileTransferErrors`` for a missing remote file, a remote directory, a short read, or a stop
    /// requested by `continuation`; `CancellationError` if the task is cancelled;
    /// ``SMBMisuseError/clientUsedAfterClosing``; ``SMBError`` if the remote file cannot be read or is shorter than
    /// `startFromFileOffset`, or the stream is closed; or the error that `stream` reports when writing to it fails.
    nonisolated(nonsending) func download(
        from remotePath: String,
        to stream: OutputStream,
        startFromFileOffset: FileOffset = 0,
        bufferSize: FileSize? = nil,
        continuation: @escaping TransferProgress
    ) async throws {
        validateTransferBufferSize(bufferSize)
        try await self.withOperation {
            let operation = "SMBClient.download"
            let remote = try self.validatePath(remotePath, operation: operation)
            try Task.checkCancellation()

            let remoteSize = try await remoteSourceSize(
                on: self,
                at: remote,
                minimumSize: startFromFileOffset,
                operation: operation
            )
            let blockSize = clampedReadBlockSize(bufferSize)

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
    blockSize: FileSize,
    makePath: Bool,
    atomic: Bool,
    operation: String,
    continuation: SMBClient.TransferProgress,
    makeReader: () async throws -> some UploadBlockReader
) async throws {
    let offset = mode.offset
    try Task.checkCancellation()
    let existingSize = try await validateRemoteDestination(
        on: connection,
        at: remote,
        mode: mode,
        operation: operation
    )
    try await validateOrCreateRemoteParent(
        on: connection,
        for: remote,
        makePath: makePath,
        operation: operation
    )

    let target = atomic ? try await uniqueRemoteTemporaryPath(near: remote, on: connection) : remote
    let flags: SMBFile.OpenFlags = switch mode {
    case .resume: [.write]
    case .createNew: [.write, .create, .exclusive]
    case .overwrite: atomic ? [.write, .create, .exclusive] : [.write, .create, .truncate]
    }
    // Only a resumed upload written in place finds old bytes past its start; the open takes care of the others.
    let truncatesTarget = if case .resume = mode, !atomic, let existingSize {
        existingSize > offset
    }
    else {
        false
    }

    // Cleanup owns only a temporary file successfully created by this transfer.
    var shouldRemoveRemoteTemp = false
    defer {
        if shouldRemoveRemoteTemp {
            await SMBMisuseScope.cleanUp { try await connection.deleteFile(path: target) }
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
            blockSize: blockSize,
            keepsPrefix: !atomic,
            truncatesTarget: truncatesTarget,
            operation: operation,
            onTargetOpened: { shouldRemoveRemoteTemp = atomic },
            continuation: continuation
        )
    }
    catch let error as SMBError where !atomic && mode == .createNew && error.isAlreadyExists {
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
            catch let error as SMBError where error.isAlreadyExists {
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

/// Counts the bytes of one transfer and reports each block to its ``SMBClient/TransferProgress`` callback.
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
    mutating func record(_ byteCount: FileSize, continuation: SMBClient.TransferProgress) async throws {
        transferred += byteCount
        let now = DispatchTime.now()
        let elapsed = TimeInterval(now.uptimeNanoseconds - lastReport.uptimeNanoseconds) / 1_000_000_000
        lastReport = now
        guard await continuation(transferred, totalBytes ?? transferred, byteCount, elapsed) else {
            throw SMBFileTransferErrors.transferCancelled
        }
    }
}

/// Reads the remote file in blocks, several of them in flight, and hands them in order to the background writer, so the
/// local write of one block overlaps the network reads of the next ones. Reports progress after each block.
private func transferRemoteFileToWriter(
    on connection: SMBClient,
    remote: String,
    writer: some DownloadBlockWriter,
    startingOffset: FileOffset,
    blockSize: FileSize,
    totalBytes: FileSize,
    operation: String,
    continuation: SMBClient.TransferProgress
) async throws {
    let file = try await connection.openFile([.read], path: remote)
    defer { try? await file.close() }

    var tracker = ProgressTracker(totalBytes: totalBytes)

    try await withOrderedBlocks(window: SMBBlockWindow(blockSize: blockSize)) { index in
        let start = FileSize(index) * blockSize
        return start < totalBytes ? start ..< start + min(blockSize, totalBytes - start) : nil
    } process: { (range: Range<FileSize>) in
        let count = range.upperBound - range.lowerBound
        let data = try await file.pread(upTo: count, at: startingOffset + range.lowerBound, blockSize: blockSize)
        return (count, data ?? Data())
    } consume: { count, data in
        if !data.isEmpty {
            try await writer.append(data)
            try await tracker.record(FileSize(data.count), continuation: continuation)
        }
        guard FileSize(data.count) == count else {
            throw SMBFileTransferErrors.shortRead(expected: totalBytes, actual: tracker.transferred)
        }
        return true
    }
    try await file.close()
}

/// Writes blocks produced by the read-ahead reader to the remote file, so the local read of one block overlaps the
/// network writes of the previous ones. Reports progress as the server acknowledges each block, in order. When
/// `totalBytes` is `nil`, the transfer ends at the reader's first empty block.
///
/// With `keepsPrefix`, each block is sent only after the server acknowledged the previous one. The size of a partial
/// file then tells what it holds, so a later transfer can resume from it. Blocks in flight together can reach the file
/// in any order, and leave a hole that its size does not show when the transfer is interrupted.
///
/// With `truncatesTarget`, what the file holds past `startingOffset` is discarded before the first block is written.
/// At the end would be too late: the size of a partial file would count old bytes as uploaded.
private func transferReaderToRemoteFile(
    on connection: SMBClient,
    reader: some UploadBlockReader,
    target: String,
    flags: SMBFile.OpenFlags,
    startingOffset: FileOffset,
    totalBytes: FileSize?,
    blockSize: FileSize,
    keepsPrefix: Bool,
    truncatesTarget: Bool,
    operation: String,
    onTargetOpened: () -> Void,
    continuation: SMBClient.TransferProgress
) async throws {
    let file = try await connection.openFile(flags, path: target)
    onTargetOpened()
    defer { try? await file.close() }
    if truncatesTarget {
        try await file.truncate(toSize: startingOffset)
    }

    var tracker = ProgressTracker(totalBytes: totalBytes)
    // Blocks are produced one at a time, so this only moves forward.
    let produced = Protected<FileSize>(0, label: "com.ruinelson.SwiftSMB.SMBClient.upload.produced")
    let window = SMBBlockWindow(blockSize: blockSize, oneAtATime: keepsPrefix)

    try await withOrderedBlocks(window: window) { _ in
        let start = produced.current
        // Without a known length, only an empty block ends the transfer.
        let remaining = totalBytes.map { $0 - start }
        guard remaining != 0 else { return nil }
        var data = try await reader.next()
        if let remaining, FileSize(data.count) > remaining {
            data = data.prefix(Int(remaining))
        }
        guard !data.isEmpty else { return nil }
        produced.current = start + FileSize(data.count)
        return UploadBlock(data: data, offset: startingOffset + start)
    } process: { (block: UploadBlock) in
        try await file.pwrite(block.data, at: block.offset, blockSize: blockSize)
    } consume: { written in
        try await tracker.record(written, continuation: continuation)
        return true
    }
    if let totalBytes, tracker.transferred < totalBytes {
        throw SMBFileTransferErrors.shortRead(expected: totalBytes, actual: tracker.transferred)
    }
    try await file.close()
}

/// A block of an upload and where it goes in the remote file.
private struct UploadBlock: Sendable {
    let data: Data
    let offset: FileOffset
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
    init(writingDirectlyTo url: URL, offset: FileOffset, operation: String) throws {
        if !FileManager.default.fileExists(atPath: url.path) {
            guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
                throw SMBError.posix(
                    code: POSIXErrorCode.EIO.rawValue,
                    operation: operation,
                    message: "Unable to create local file"
                )
            }
        }

        let handle = try FileHandle(forWritingTo: url)
        let existingSize = try handle.seekToEnd()
        guard existingSize >= offset else {
            try? handle.close()
            throw SMBError.invalidArgument(
                .localFileShorterThanResumeOffset,
                operation: operation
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
    private let blockSize: FileSize
    /// The result of the most recent read-ahead. Guarded by `queue`.
    private var buffered: Result<Data, Swift.Error> = .success(Data())

    init(reading url: URL, offset: FileOffset, blockSize: FileSize) throws {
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
            self.buffered = Result { try self.handle.read(upToCount: Int(clamping: self.blockSize)) ?? Data() }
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
    private let blockSize: FileSize
    private let operation: String
    /// The bytes left to read before `limit`, or `nil` to read until the end of the stream. Guarded by `queue`.
    private var remaining: FileSize?
    /// The result of the most recent read-ahead, or `nil` until the first block is requested. Guarded by `queue`.
    private var buffered: Result<Data, Swift.Error>?

    init(
        reading stream: InputStream,
        limit: FileSize?,
        blockSize: FileSize,
        operation: String
    ) {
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
        let count = Int(clamping: min(blockSize, remaining ?? .max))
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
        remaining = remaining.map { $0 - FileSize(filled) }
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
    private let operation: String
    /// The first error raised by a queued write. Guarded by `queue`.
    private var pendingError: Swift.Error?

    init(writingTo stream: OutputStream, operation: String) {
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
private func openStream(_ stream: Stream, operation: String) throws {
    if stream.streamStatus == .notOpen {
        stream.open()
    }
    switch stream.streamStatus {
    case .closed:
        throw SMBError.posix(
            code: POSIXErrorCode.EBADF.rawValue,
            operation: operation,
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
    operation: String,
    message: String
) -> Swift.Error {
    stream.streamError ?? SMBError.posix(
        code: POSIXErrorCode.EIO.rawValue,
        operation: operation,
        message: message
    )
}

// MARK: - Validation & Preparation

/// Checks the destination of an upload before anything is created on the server. The server is asked, never the cache.
///
/// - Returns: The size of the existing destination, or `nil` if there is none.
private func validateRemoteDestination(
    on connection: SMBClient,
    at path: String,
    mode: TransferMode,
    operation: String
) async throws -> FileSize? {
    if case let .resume(offset) = mode {
        return try await validateRemoteFile(on: connection, at: path, minimumSize: offset, operation: operation).size
    }
    guard let stat = try await connection.statOnServer(path: path) else {
        return nil
    }
    switch stat.type {
    case .file, .link:
        guard mode == .overwrite else {
            throw SMBFileTransferErrors.remoteFileAlreadyExists(path: path)
        }
        return stat.size
    case .directory:
        throw SMBFileTransferErrors.remotePathIsADirectory(path: path)
    default:
        throw SMBError.posix(
            code: POSIXErrorCode.EINVAL.rawValue,
            operation: operation,
            message: "Remote destination is not a file"
        )
    }
}

/// The size of the file an upload resumes, or `nil` if it does not exist. The server is asked, never the cache: a stale
/// size would corrupt the file.
private func existingRemoteFileSize(
    on connection: SMBClient,
    at path: String,
    operation: String
) async throws -> FileSize? {
    let stat: SMBStat
    do {
        stat = try await SMBStat(Bridge.fileStatistics(context: connection.requireContext(), path: path))
    }
    catch let error as SMBError where error.isNotFound {
        return nil
    }
    guard stat.type != .directory else {
        throw SMBFileTransferErrors.remotePathIsADirectory(path: path)
    }
    guard stat.type == .file else {
        throw SMBFileTransferErrors.remoteFileNotFound(path: path)
    }
    return stat.size
}

/// The size of the file a download reads, which must be a regular file of at least `minimumSize` bytes.
private func remoteSourceSize(
    on connection: SMBClient,
    at path: String,
    minimumSize: FileSize,
    operation: String
) async throws -> FileSize {
    try await validateRemoteFile(
        on: connection,
        at: path,
        minimumSize: minimumSize,
        operation: operation
    ).size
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
private func assertValidLocalDestination(_ url: URL, operation: String) throws {
    let parent = url.deletingLastPathComponent()
    var isDirectory = ObjCBool(false)

    guard FileManager.default.fileExists(atPath: parent.path, isDirectory: &isDirectory) else {
        throw SMBError.posix(
            code: POSIXErrorCode.ENOENT.rawValue,
            operation: operation,
            message: "Local parent directory does not exist"
        )
    }
    guard isDirectory.boolValue else {
        throw SMBError.posix(
            code: POSIXErrorCode.ENOTDIR.rawValue,
            operation: operation,
            message: "Local parent path is not a directory"
        )
    }

    if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
        throw SMBError.posix(
            code: POSIXErrorCode.EISDIR.rawValue,
            operation: operation,
            message: "Local destination is a directory"
        )
    }
}

/// Creates a uniquely-named temporary file in the same directory as `near`.
private func createUniqueLocalTempFile(near: URL, operation _: String) throws -> URL {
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
    byteCount: FileSize,
    operation: String,
    disk: LocalDiskWorker
) async throws {
    let existingSize = try await disk.perform { try localFileSize(for: source, operation: operation) }
    guard existingSize >= byteCount else {
        throw SMBError.invalidArgument(
            .localFileShorterThanResumeOffset,
            operation: operation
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
                .localFileShorterThanResumeOffset,
                operation: operation
            )
        }
        let prefix = data.prefix(Int(min(remaining, FileSize(data.count))))
        try await output.append(prefix)
        remaining -= FileSize(prefix.count)
    }
    try await output.finish()
}

/// Starts the temporary remote file of an atomic resumed upload with the first `byteCount` bytes of `remote`.
private func copyRemotePrefix(
    on connection: SMBClient,
    from remote: String,
    to target: String,
    byteCount: FileSize,
    blockSize: FileSize,
    operation: String,
    onTargetCreated: () -> Void
) async throws {
    let input = try await connection.openFile([.read], path: remote)
    defer { try? await input.close() }
    let output = try await connection.openFile([.write, .create, .exclusive], path: target)
    onTargetCreated()
    defer { try? await output.close() }

    try await connection.changeAttributes(path: target) { $0.union(.temporary) }

    try await withOrderedBlocks(window: SMBBlockWindow(blockSize: blockSize)) { index in
        let start = FileSize(index) * blockSize
        return start < byteCount ? start ..< start + min(blockSize, byteCount - start) : nil
    } process: { (range: Range<FileSize>) in
        let count = range.upperBound - range.lowerBound
        let data = try await input.pread(upTo: count, at: range.lowerBound, blockSize: blockSize) ?? Data()
        guard FileSize(data.count) == count else {
            throw SMBError.invalidArgument(
                .remoteFileShorterThanResumeOffset,
                operation: operation
            )
        }
        try await output.pwrite(data, at: range.lowerBound, blockSize: blockSize)
    } consume: { _ in
        true
    }
}

// MARK: - Atomic Commit

/// Renames the temporary upload file into place, replacing the file there.
///
/// The server replaces it in one step, so other clients never find the destination missing. When it refuses to, the
/// old file moves to a backup first, and back if the upload cannot take its place.
private func commitAtomicUpload(
    from target: String,
    to remote: String,
    on connection: SMBClient,
    operation: String
) async throws {
    do {
        try await connection.rename(from: target, to: remote, overwrite: true)
    }
    catch let error as SMBError where error.isRefusalToReplace {
        try await commitAtomicUploadThroughBackup(from: target, to: remote, on: connection, operation: operation)
    }
}

/// Renames the temporary upload file into place, moving the old file out of the way first. Until the second rename
/// nothing is at `remote`.
///
/// A file that a client opened with delete sharing cannot be replaced, but it can be renamed.
private func commitAtomicUploadThroughBackup(
    from target: String,
    to remote: String,
    on connection: SMBClient,
    operation: String
) async throws {
    // The server is asked, never the cache: a directory taken for a file would be moved to the backup.
    let existing: SMBStat.NodeType?
    do {
        let stat = try await Bridge.fileStatisticsLeavingLinks(
            context: connection.requireContext(),
            path: remote
        )
        existing = SMBStat.NodeType(stat.type)
    }
    catch let error as SMBError where error.isNotFound {
        existing = nil
    }

    let backup: String?
    switch existing {
    case .file, .link:
        let backupPath = try await uniqueRemoteTemporaryPath(near: remote, on: connection)
        try await connection.rename(from: remote, to: backupPath)
        backup = backupPath
    case .directory:
        throw SMBFileTransferErrors.remotePathIsADirectory(path: remote)
    case nil:
        backup = nil
    default:
        throw SMBError.posix(
            code: POSIXErrorCode.EINVAL.rawValue,
            operation: operation,
            message: "Remote destination is not a file"
        )
    }

    do {
        try await connection.rename(from: target, to: remote)
    }
    catch {
        if let backup {
            await SMBMisuseScope.cleanUp { try await connection.rename(from: backup, to: remote) }
        }
        throw error
    }

    if let backup {
        await SMBMisuseScope.cleanUp { try await connection.deleteFile(path: backup) }
    }
}

extension SMBError {
    /// Whether the server answered a rename that replaces its destination by refusing to replace it, with both files
    /// left as they were, so that moving the destination out of the way first may still work.
    ///
    /// It refuses because the destination is open or protected, or because it does not know how to replace a file: it
    /// then rejects the request, or ignores `ReplaceIfExists` and reports the collision. Any other failure, such as a
    /// lost connection or a timeout, leaves unknown whether the rename happened, or would fail again.
    var isRefusalToReplace: Bool {
        switch ntStatus {
        case .accessDenied?, .sharingViolation?, .cannotDelete?,
             .notSupported?, .notImplemented?, .invalidParameter?, .objectNameCollision?:
            true
        default:
            false
        }
    }
}

// MARK: - Server-Side Copy

/// Copies a remote file on the server in COPYCHUNK requests, reporting progress after each one.
///
/// Throws ``SMBFileTransferErrors/transferCancelled`` when `continuation` returned `false`. The destination was
/// validated by the caller's path rules; this function checks that it can be created (or replaced) and tells the cache
/// attached to `connection` about the change.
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
    continuation: SMBClient.TransferProgress
) async throws {
    let context = try connection.requireContext()
    try context.requireWritable(operation: "SMBClient.copyFile")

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
            catch let error as SMBError where exclusive && error.isAlreadyExists {
                // The destination appeared after the check.
                guard overwrite else {
                    throw SMBFileTransferErrors.remoteFileAlreadyExists(path: destinationPath)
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
            catch let error as SMBError where !exclusive && error.isNotFound {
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
    continuation: SMBClient.TransferProgress
) async throws {
    var tracker = ProgressTracker(totalBytes: copy.fileSize)
    do {
        // Stop at the size, not at an empty step: a cancellation after the last request must not discard a complete
        // copy.
        while tracker.transferred < copy.fileSize {
            try Task.checkCancellation()
            let written = try await Bridge.copyNextChunks(context: context, copy: copy)
            try await tracker.record(written, continuation: continuation)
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
/// - Throws: ``SMBFileTransferErrors/remoteFileAlreadyExists(path:)`` for an existing file when `overwrite` is `false`,
/// ``SMBFileTransferErrors/remotePathIsADirectory(path:)`` for a directory, and
/// ``SMBError/InvalidArgumentReason/sourceAndDestinationAreTheSameFile`` when replacing would empty the source.
private func copyDestinationExists(
    source: String,
    destination: String,
    overwrite: Bool,
    context: Bridge.Context
) async throws -> Bool {
    let destinationStat: Bridge.Stat
    do {
        destinationStat = try await Bridge.fileStatistics(context: context, path: destination)
    }
    catch let error as SMBError where error.isNotFound {
        return false
    }

    switch destinationStat.type {
    case .file, .link:
        guard overwrite else {
            throw SMBFileTransferErrors.remoteFileAlreadyExists(path: destination)
        }
        // Replacing truncates the destination first, which would empty the source if they are the same file.
        if try await isSameFile(source, destination, destinationStat: destinationStat, context: context) {
            throw SMBError.invalidArgument(.sourceAndDestinationAreTheSameFile, operation: "SMBClient.copyFile")
        }
        return true
    case .directory:
        throw SMBFileTransferErrors.remotePathIsADirectory(path: destination)
    default:
        throw SMBError.posix(
            code: POSIXErrorCode.EINVAL.rawValue,
            operation: "SMBClient.copyFile",
            message: "Remote destination is not a file"
        )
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
        guard let slash = path.utf8.lastIndex(of: UInt8(ascii: "/")) else {
            return ("", path[...])
        }
        return (path[..<slash], path[path.utf8.index(after: slash)...])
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
        await Bridge.closeDir(context: context, directory: directory)
        throw error
    }
    await Bridge.closeDir(context: context, directory: directory)
    return listsSource && listsDestination
}

// MARK: - Block Size & Offsets

/// Validates a caller-preferred transfer buffer size before clamping it to server limits.
private func validateTransferBufferSize(_ preferred: FileSize?) {
    guard let preferred else {
        return
    }
    precondition(
        preferred > 0 && preferred <= FileSize(Int.max),
        "bufferSize must be greater than zero and fit in Int"
    )
}

// MARK: - Remote Validation

extension SMBClient {
    /// Like ``statOnServer(path:)``, but returns the metadata of what a link leads to also when the server leaves it to
    /// the client.
    func statFollowingLinks(path: String) async throws -> SMBStat? {
        let stat = try await statOnServer(path: path)
        guard stat?.type == .link else { return stat }
        do {
            return try await SMBStat(Bridge.fileStatistics(context: requireContext(), path: path))
        }
        catch let error as SMBError where error.isNotFound {
            return nil
        }
    }
}

/// Validates that a remote path exists, is a regular file, and is large enough for a resume offset. The server is
/// asked,
/// never the cache: with a stale size, a transfer would leave part of the file out.
@discardableResult
private func validateRemoteFile(
    on connection: SMBClient,
    at path: String,
    minimumSize: FileSize,
    operation: String
) async throws -> SMBStat {
    let stat: SMBStat
    do {
        stat = try await SMBStat(Bridge.fileStatistics(context: connection.requireContext(), path: path))
    }
    catch let error as SMBError where error.isNotFound {
        throw SMBFileTransferErrors.remoteFileNotFound(path: path)
    }
    guard stat.type != .directory else {
        throw SMBFileTransferErrors.remotePathIsADirectory(path: path)
    }
    guard stat.type == .file else {
        throw SMBFileTransferErrors.remoteFileNotFound(path: path)
    }
    guard stat.size >= minimumSize else {
        throw SMBError.invalidArgument(
            .remoteFileShorterThanResumeOffset,
            operation: operation
        )
    }
    return stat
}

/// Validates or creates the parent directory for a remote destination path.
private func validateOrCreateRemoteParent(
    on connection: SMBClient,
    for path: String,
    makePath: Bool,
    operation _: String
) async throws {
    let parent = path.removingLastPathComponent
    guard !parent.isEmpty else { return }

    guard let stat = try await connection.statFollowingLinks(path: parent) else {
        guard makePath else {
            throw SMBFileTransferErrors.remoteDirectoryNotFound(path: parent)
        }
        try await connection.createDirectory(path: parent, makePath: true)
        return
    }
    guard stat.type == .directory else {
        throw SMBFileTransferErrors.remotePathIsAFile(path: parent)
    }
}

// MARK: - Local File Helpers

/// Returns the size of a local regular file.
private func localFileSize(for url: URL, operation: String) throws -> FileSize {
    var isDirectory = ObjCBool(false)
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
        throw SMBError.posix(
            code: POSIXErrorCode.ENOENT.rawValue,
            operation: operation,
            message: "Local file does not exist"
        )
    }
    guard !isDirectory.boolValue else {
        throw SMBError.posix(
            code: POSIXErrorCode.EISDIR.rawValue,
            operation: operation,
            message: "Local path is a directory"
        )
    }

    let attributes = try FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
    guard attributes[.type] as? FileAttributeType == .typeRegular else {
        throw SMBError.posix(
            code: POSIXErrorCode.EINVAL.rawValue,
            operation: operation,
            message: "Local source must be a regular file"
        )
    }
    if let size = attributes[.size] as? NSNumber {
        return size.uint64Value
    }
    if let size = attributes[.size] as? FileSize {
        return size
    }
    if let size = attributes[.size] as? Int, size >= 0 {
        return .init(size)
    }

    throw SMBError.invalidArgument(.unableToDetermineLocalFileSize, operation: operation)
}

/// Builds a temporary remote path that does not currently exist.
private func uniqueRemoteTemporaryPath(near remote: String, on connection: SMBClient) async throws -> String {
    for _ in 0 ..< 100 {
        let name = "partial-xfer.\(Foundation.UUID().uuidString).tmp"
        let directory = remote.removingLastPathComponent
        let candidate = directory.isEmpty ? name : directory.appendingPathComponent(name)
        if try await connection.statOnServer(path: candidate) == nil {
            return candidate
        }
    }

    throw SMBError.unknown(
        operation: "SMBClient.uniqueRemoteTemporaryPath",
        message: "Unable to create a unique temporary remote path"
    )
}

/// Whether there is a symbolic link at `url`, wherever it leads. `fileExists` follows links, so it misses those that
/// lead nowhere.
private func isLocalLink(_ url: URL) -> Bool {
    (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
}

/// Creates the empty file that a dangling link leads to, and returns whether that worked. `FileManager.createFile`
/// would replace the link instead.
private func createTarget(ofDanglingLink url: URL) -> Bool {
    #if os(Windows)
        let handle = windowsPath(url).withCString(encodedAs: UTF16.self) { path in
            CreateFileW(path, DWORD(GENERIC_WRITE), 0, nil, DWORD(OPEN_ALWAYS), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        guard handle != INVALID_HANDLE_VALUE else { return false }
        CloseHandle(handle)
    #else
        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_CLOEXEC, 0o666)
        guard descriptor >= 0 else { return false }
        close(descriptor)
    #endif
    return true
}

#if os(Windows)
    private func windowsPath(_ url: URL) -> String {
        url.withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } ?? url.path }
    }
#endif

/// Moves a completed temporary file into its final destination.
private func moveTempFile(_ temp: URL, to destination: URL) throws {
    if FileManager.default.fileExists(atPath: destination.path) || isLocalLink(destination) {
        try replaceItem(at: destination, withItemAt: temp)
    }
    else {
        try FileManager.default.moveItem(at: temp, to: destination)
    }
}

/// Replaces `destination` with `temp` in one step. A link is replaced itself, not its target.
private func replaceItem(at destination: URL, withItemAt temp: URL) throws {
    #if os(Windows)
        // Foundation has no `replaceItemAt` on Windows: it traps with "not yet implemented". `MoveFileExW` replaces an
        // existing file in one call, as the Foundation method does elsewhere.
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
        // On Darwin, `replaceItemAt` fails for any link.
        guard !isLocalLink(destination) else {
            guard rename(temp.path, destination.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            return
        }
        _ = try FileManager.default.replaceItemAt(destination, withItemAt: temp)
    #endif
}
