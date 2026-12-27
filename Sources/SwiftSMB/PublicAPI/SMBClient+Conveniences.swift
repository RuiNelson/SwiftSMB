#if canImport(Android)
    import Android
#endif
import Foundation
import PathWorks

public extension SMBClient {
    /// The default read block size accepted by the server.
    ///
    /// This value is the configured transfer block size, or the library default, clamped to ``maxReadSize``.
    ///
    /// - Throws: ``SMBError`` if the connection is closed or no valid block size can be determined.
    var acceptedReadBlockSize: FileSize {
        get async throws {
            try await self.withOperation {
                try await acceptedReadBlockSize()
            }
        }
    }

    /// The default write block size accepted by the server.
    ///
    /// This value is the configured transfer block size, or the library default, clamped to ``maxWriteSize``.
    ///
    /// - Throws: ``SMBError`` if the connection is closed or no valid block size can be determined.
    var acceptedWriteBlockSize: FileSize {
        get async throws {
            try await self.withOperation {
                try await acceptedWriteBlockSize()
            }
        }
    }

    /// Reads an entire file into memory.
    ///
    /// - Parameters:
    ///   - path: The path to the file, relative to the share root.
    ///   - chunkSize: The preferred read block size. Values above the server maximum are clamped automatically.
    /// - Returns: The file contents.
    /// - Throws: ``SMBError`` if the file cannot be opened or read.
    func loadFile(path: String, chunkSize: FileSize? = nil) async throws -> Data {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: .smbClientLoadFile)
            let file = try await openFile([.read], path: path)
            defer { try? await file.close() }
            return try await file.readAll(transferChunkSize: chunkSize)
        }
    }

    /// Writes data to a file.
    ///
    /// By default, this creates the file if needed and truncates any existing file at `path`.
    ///
    /// - Parameters:
    ///   - data: The bytes to write.
    ///   - path: The path to write, relative to the share root.
    ///   - flags: How to open the file. They must include ``SMBOpenFlags/write``.
    ///   - chunkSize: The preferred write block size. Values above the server maximum are clamped automatically.
    /// - Throws: ``SMBError`` if the file cannot be opened or written.
    func dumpToFile(
        _ data: Data,
        path: String,
        flags: SMBOpenFlags = [.write, .create, .truncate],
        chunkSize: FileSize? = nil
    ) async throws {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: .smbClientDumpToFile)
            let file = try await openFile(flags, path: path)
            defer { try? await file.close() }
            _ = try await file.write(data, transferChunkSize: chunkSize)
        }
    }

    /// Lists all entries in a directory.
    ///
    /// While a cache is attached with ``SMBClient/attachCache(_:)``, the cache may answer instead of the server.
    /// Directories read through an ``SMBDirectory`` handle never use the cache.
    ///
    /// - Parameter path: The directory path, relative to the share root.
    /// - Returns: The directory entries returned by the server.
    /// - Throws: ``SMBError`` if the directory cannot be opened or read.
    func listDirectory(path: String = "") async throws -> [SMBDirectoryEntry] {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: .smbClientListDirectory, allowRoot: true)
            func listOnServer() async throws -> [SMBDirectoryEntry] {
                let directory = try await openDirectory(path: path)
                defer { await directory.close() }
                return try await directory.readAll()
            }

            guard let cache else {
                return try await listOnServer()
            }

            return try await withCacheRequest(on: cache) { request in
                if let entries = await cache.retrieveDirectoryListing(path: path, request: request) {
                    return entries
                }

                let entries = try await listOnServer()
                await cache.storeDirectoryListing(entries, path: path, request: request)
                return entries
            }
        }
    }

    /// Removes a file, link, or directory.
    ///
    /// Directories are removed recursively: all children are removed first, then the directory itself. The share root
    /// cannot be removed through this convenience method.
    ///
    /// - Parameter path: The path to remove, relative to the share root.
    /// - Throws: ``SMBError`` if the path cannot be inspected or removed, or `CancellationError` if the task is
    /// cancelled between items. Items removed before cancellation stay removed.
    func delete(path: String) async throws {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: .smbClientDelete, allowRoot: false)
            try Task.checkCancellation()

            let entryStat = try await stat(path: path)
            guard entryStat.type == .directory else {
                try Task.checkCancellation()
                try await deleteFile(path: path)
                return
            }

            let entries = try await listDirectory(path: path)
            for entry in entries where entry.name != "." && entry.name != ".." {
                try Task.checkCancellation()
                try await delete(path: path.appendingPathComponent(entry.name))
            }
            try Task.checkCancellation()
            try await deleteDirectory(path: path)
        }
    }

    /// Copies a file from one path to another on the connected share using server-side copy.
    ///
    /// Data is copied directly on the server without transferring through the client. The source file must exist and
    /// must not be a directory.
    ///
    /// By default the destination must not exist: if it does, the method throws an ``SMBError`` whose cause is
    /// ``SMBError/InvalidArgumentException/remoteDestinationAlreadyExists`` (its ``SMBError/posixCode`` is `EEXIST`).
    /// If the copy fails or is cancelled after it created the destination, the partial destination file is removed;
    /// that includes `overwrite: true` when there was no destination to replace. A lost connection, or a call to
    /// ``SMBClient/close()`` while the copy runs, can leave the partial file behind, as nothing can reach the
    /// server to remove it.
    ///
    /// With `overwrite` set to `true` an existing destination file is replaced. The server truncates it when the copy
    /// starts, so a copy that fails or is cancelled leaves the destination partially written and the previous contents
    /// lost; copy to a new path and move it into place when that matters. Copying a file onto itself throws
    /// ``SMBError/InvalidArgumentException/sourceAndDestinationAreTheSameFile``.
    ///
    /// The copy stops between requests when the task is cancelled, and throws `CancellationError`. To follow the
    /// progress or stop the copy, use ``copyFile(from:to:overwrite:continuation:)``.
    ///
    /// - Parameters:
    ///   - sourcePath: The source file path, relative to the share root.
    ///   - destinationPath: The destination file path, relative to the share root.
    ///   - overwrite: A Boolean value indicating whether to replace an existing destination file.
    /// - Throws: ``SMBError`` if the source cannot be opened or is a directory, the destination exists and `overwrite`
    /// is `false` or is not a file, or the server does not support server-side copy, or `CancellationError` if the task
    /// is cancelled.
    func copyFile(from sourcePath: String, to destinationPath: String, overwrite: Bool = false) async throws {
        let progress: SMBTransferProgress = { _, _, _, _ in true }
        try await copyFile(from: sourcePath, to: destinationPath, overwrite: overwrite, continuation: progress)
    }

    /// Copies a file on the share using server-side copy, reporting progress.
    ///
    /// Behaves like ``copyFile(from:to:overwrite:)``. The server copies the file in requests of up to its advertised
    /// chunk limits (typically a few megabytes), and `continuation` is called after each one. The
    /// copy waits for it to return before it sends the next request. Return `true` to continue, or `false` to stop the
    /// copy, which throws ``SMBFileTransferErrors/transferCancelled``; the destination is then removed if the copy
    /// created it, and left partially written if it replaced an existing file.
    ///
    /// - Parameters:
    ///   - sourcePath: The source file path, relative to the share root.
    ///   - destinationPath: The destination file path, relative to the share root.
    ///   - overwrite: A Boolean value indicating whether to replace an existing destination file.
    ///   - continuation: A progress closure; see ``SMBTransferProgress``. The total is the size of the source.
    /// - Throws: ``SMBError`` as ``copyFile(from:to:overwrite:)`` does, or `CancellationError` if the task is
    /// cancelled.
    func copyFile(
        from sourcePath: String,
        to destinationPath: String,
        overwrite: Bool = false,
        continuation: @escaping SMBTransferProgress
    ) async throws {
        try await self.withOperation {
            let sourcePath = try self.validatePath(sourcePath, operation: .smbClientCopyFile)
            let destinationPath = try self.validatePath(destinationPath, operation: .smbClientCopyFile)
            // Before anything reaches the server: a cancelled task must not create (and remove) a destination.
            try Task.checkCancellation()
            try await copyRemoteFile(
                on: self,
                from: sourcePath,
                to: destinationPath,
                overwrite: overwrite,
                continuation: continuation
            )
        }
    }

    /// Returns a read block size accepted by the server.
    ///
    /// - Parameter preferredBlockSize: A preferred block size, or `nil` to use the connection configuration/default.
    /// - Returns: The smaller of the preferred size and server maximum.
    /// - Throws: ``SMBError`` if no valid block size can be determined.
    func acceptedReadBlockSize(_ preferredBlockSize: FileSize? = nil) async throws -> FileSize {
        try await self.withOperation {
            try await acceptedBlockSize(
                preferredBlockSize,
                serverMaximum: maxReadSize,
                operation: .smb2GetMaxReadSize
            )
        }
    }

    /// Returns a write block size accepted by the server.
    ///
    /// - Parameter preferredBlockSize: A preferred block size, or `nil` to use the connection configuration/default.
    /// - Returns: The smaller of the preferred size and server maximum.
    /// - Throws: ``SMBError`` if no valid block size can be determined.
    func acceptedWriteBlockSize(_ preferredBlockSize: FileSize? = nil) async throws -> FileSize {
        try await self.withOperation {
            try await acceptedBlockSize(
                preferredBlockSize,
                serverMaximum: maxWriteSize,
                operation: .smb2GetMaxWriteSize
            )
        }
    }

    /// Clamps a preferred block size to a server maximum.
    private func acceptedBlockSize(
        _ preferredBlockSize: FileSize?,
        serverMaximum: FileSize,
        operation: SMBError.InvalidArgumentOperation
    ) throws -> FileSize {
        let chunkSize = preferredBlockSize ?? configuration.transferBlockSize ?? 65536
        guard chunkSize > 0 else {
            throw SMBError.invalidArgument(
                cause: .blockSizeMustBeGreaterThanZero,
                onOperation: operation
            )
        }
        guard serverMaximum > 0 else {
            throw SMBError.invalidArgument(
                cause: .serverMaximumBlockSizeMustBeGreaterThanZero,
                onOperation: operation
            )
        }
        return min(chunkSize, serverMaximum)
    }
}
