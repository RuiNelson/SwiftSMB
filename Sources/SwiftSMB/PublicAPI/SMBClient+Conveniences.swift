#if canImport(Android)
    import Android
#endif
import Foundation
import PathWorks

public extension SMBClient {
    /// Writes data to a file.
    ///
    /// By default, this creates the file if needed and truncates any existing file at `path`. The blocks are sent
    /// one at a time, so a write that fails or is cancelled leaves the start of `data` in the file, without holes.
    ///
    /// - Parameters:
    ///   - data: The bytes to write.
    ///   - path: The path to write, relative to the share root.
    ///   - flags: How to open the file. They must include ``SMBFile/OpenFlags/write``.
    ///   - blockSize: The preferred write block size. Values above the server maximum are clamped automatically. Zero
    /// stops the process.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing``, ``SMBFileTransferErrors``, ``SMBError``, or
    /// `CancellationError`.
    func dumpToFile(
        _ data: Data,
        path: String,
        flags: SMBFile.OpenFlags = [.write, .create, .truncate],
        blockSize: FileSize? = nil
    ) async throws {
        if let blockSize {
            precondition(blockSize > 0, "blockSize must be greater than zero")
        }
        try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.dumpToFile")
            // With flags that only read and no data, neither the open nor the write would refuse.
            try requireContext().requireWritable(operation: "SMBClient.dumpToFile")
            let file = try await openFile(flags, path: path)
            defer { try? await file.close() }
            _ = try await file.write(data, blockSize: blockSize)
        }
    }

    /// Lists entries in a directory, excluding `.` and `..`.
    ///
    /// While a cache is attached with ``SMBClient/attachCache(_:)``, the cache may answer each directory's listing
    /// instead of the server. Directories read through an ``SMBDirectory`` handle never use the cache.
    ///
    /// When `recursive` is `true`, subdirectories are traversed depth-first: each subdirectory's entries follow the
    /// subdirectory's own entry. A symbolic link to a directory is listed, and only entered with `followLinks`. Telling
    /// links from directories takes one more round trip for each subdirectory, since some servers, such as Samba, list
    /// both alike.
    ///
    /// - Parameters:
    ///   - path: The directory path, relative to the share root. An empty path is the share root.
    ///   - recursive: Whether to include descendants of subdirectories.
    ///   - followLinks: Whether a recursive listing also enters the directories that symbolic links lead to. One that
    /// is already being listed is not entered again.
    /// - Returns: The directory entries, excluding `.` and `..`.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing``, ``SMBError``, or `CancellationError`.
    func listDirectory(
        path: String = "",
        recursive: Bool = false,
        followLinks: Bool = false
    ) async throws -> [SMBDirectory.Entry] {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.listDirectory", allowRoot: true)
            guard recursive else {
                return try await listSingleDirectory(path: path)
            }
            let ancestors: [UInt64] = if followLinks {
                try await [Bridge.fileStatistics(context: requireContext(), path: path).inode]
            }
            else {
                []
            }
            return try await listTree(path: path, followLinks: followLinks, ancestors: ancestors)
        }
    }

    /// The most directories inside one another that a listing enters when it cannot tell whether it has been there.
    private static var maximumUnidentifiedDepth: Int {
        64
    }

    /// Lists a validated directory and its descendants.
    ///
    /// - Parameter ancestors: The inodes of the directory and of those it was reached through, when links are followed.
    private func listTree(
        path: String,
        followLinks: Bool,
        ancestors: [UInt64]
    ) async throws -> [SMBDirectory.Entry] {
        var result: [SMBDirectory.Entry] = []
        for entry in try await listSingleDirectory(path: path) {
            try Task.checkCancellation()
            result.append(entry)
            let childPath = path.isEmpty ? entry.name : path.appendingPathComponent(entry.name)
            var childAncestors = ancestors
            if followLinks {
                guard let inode = try await directoryInode(of: entry, path: childPath),
                      inode == 0 ? ancestors.count < Self.maximumUnidentifiedDepth : !ancestors.contains(inode) else {
                    continue
                }
                childAncestors.append(inode)
            }
            else {
                guard entry.stat.type == .directory,
                      try await Bridge.itemStatistics(context: requireContext(), path: childPath).type == .directory else {
                    continue
                }
            }
            result += try await listTree(path: childPath, followLinks: followLinks, ancestors: childAncestors)
        }
        return result
    }

    /// The inode of the directory that a listed entry is or leads to, or `nil` if there is none.
    private func directoryInode(of entry: SMBDirectory.Entry, path: String) async throws -> UInt64? {
        switch entry.stat.type {
        case .directory:
            return entry.stat.inode
        case .link:
            do {
                let target = try await Bridge.fileStatistics(context: requireContext(), path: path)
                return target.type == .directory ? target.inode : nil
            }
            catch let error as SMBError where error.isNotFound || error.ntStatus == .stoppedOnSymlink {
                // It leads nowhere, or out of the share.
                return nil
            }
        default:
            return nil
        }
    }

    /// Lists the entries of a directory whose names match a pattern, excluding `.` and `..`.
    ///
    /// The server picks the entries, so in a large directory this takes a fraction of the time of listing it all:
    ///
    /// ```swift
    /// let photos = try await client.listDirectory(path: "Photos", matching: "IMG_*.jpg")
    /// ```
    ///
    /// In a pattern, `*` stands for any characters, also none, and `?` for exactly one. The server decides whether case
    /// matters, and usually it does not. A Windows server also looks at the short name a file may have besides its own,
    /// such as `REPORT~1.HTM` for `report.html`, so `*.htm` can match that file too.
    ///
    /// A cache attached with ``SMBClient/attachCache(_:)`` neither answers nor learns from these listings.
    ///
    /// - Parameters:
    ///   - path: The directory path, relative to the share root. An empty path is the share root.
    ///   - pattern: What the names must match. Subdirectories are listed if their own names do, and are not searched.
    /// - Returns: The entries that match, none if there are no such names.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing``, ``SMBError``, with
    /// ``SMBError/InvalidArgumentReason/invalidPattern(_:)`` for a pattern that no name could match, or
    /// `CancellationError`.
    func listDirectory(path: String = "", matching pattern: String) async throws -> [SMBDirectory.Entry] {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.listDirectory", allowRoot: true)
            try SMBPathValidation.validatePattern(pattern, operation: "SMBClient.listDirectory")
            return try await listOnServer(path: path, matching: pattern)
        }
    }

    /// Lists the direct entries of one validated directory on the server, excluding `.` and `..`.
    private func listOnServer(path: String, matching pattern: String = "*") async throws -> [SMBDirectory.Entry] {
        func listLargeDirectory() async throws -> [SMBDirectory.Entry] {
            let directory = try await openDirectory(path: path, matching: pattern)
            defer { await directory.close() }
            return try await directory.readAll()
        }

        try Task.checkCancellation()
        let entries = if let entries = try await Bridge.listDir(
            context: requireContext(),
            path: path,
            pattern: pattern
        ) {
            entries.map { SMBDirectory.Entry($0, inDirectory: path) }
        }
        else {
            try await listLargeDirectory()
        }
        return entries.filter { $0.name != "." && $0.name != ".." }
    }

    /// Lists the direct entries of one validated directory, excluding `.` and `..`, consulting and updating the cache.
    private func listSingleDirectory(path: String) async throws -> [SMBDirectory.Entry] {
        guard let cache else {
            return try await listOnServer(path: path)
        }

        return try await withCacheRequest(on: cache) { request in
            if let entries = await cache.retrieveDirectoryListing(path: path, request: request) {
                return entries.filter { $0.name != "." && $0.name != ".." }
            }

            let entries = try await listOnServer(path: path)
            await cache.storeDirectoryListing(entries, path: path, request: request)
            return entries
        }
    }

    /// Removes a file, link, or directory.
    ///
    /// Missing paths are treated as a no-op. Directories are removed recursively: all children are removed first, then
    /// the directory itself. A symbolic link is removed itself, and what it leads to stays. The share root cannot be
    /// removed through this convenience method.
    ///
    /// - Parameter path: The path to remove, relative to the share root.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing``, ``SMBError`` if the path cannot be inspected or removed, or
    /// `CancellationError` if the task is cancelled between items. Items removed before cancellation stay removed.
    func delete(path: String) async throws {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.delete", allowRoot: false)
            try Task.checkCancellation()
            // A path that is missing from the snapshot is no success.
            try requireContext().requireWritable(operation: "SMBClient.delete")

            // The server is asked about the item itself: it may follow links, and what they lead to is not to be
            // removed.
            let type: Bridge.NodeType
            do {
                type = try await Bridge.itemStatistics(context: requireContext(), path: path).type
            }
            catch let error as SMBError where error.isNotFound {
                return
            }
            guard type == .directory else {
                try Task.checkCancellation()
                try await deleteFile(path: path)
                return
            }

            // A cached listing may lack what others created since, and the directory is only removed once it is empty.
            let entries = try await listOnServer(path: path)
            for entry in entries {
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
    /// By default the destination must not exist: if it does, the method throws
    /// ``SMBFileTransferErrors/remoteFileAlreadyExists(path:)``. If the copy fails or is cancelled after it created the
    /// destination, the partial destination file is removed; that includes `overwrite: true` when there was no
    /// destination to replace. A lost connection, or a call to ``SMBClient/close()`` while the copy runs, can leave the
    /// partial file behind, as nothing can reach the server to remove it.
    ///
    /// With `overwrite` set to `true` an existing destination file is replaced. The server truncates it when the copy
    /// starts, so a copy that fails or is cancelled leaves the destination partially written and the previous contents
    /// lost; copy to a new path and move it into place when that matters. Copying a file onto itself throws
    /// ``SMBError/InvalidArgumentReason/sourceAndDestinationAreTheSameFile``.
    ///
    /// The copy stops between requests when the task is cancelled, and throws `CancellationError`. To follow the
    /// progress or stop the copy, use ``copyFile(from:to:overwrite:continuation:)``.
    ///
    /// - Parameters:
    ///   - sourcePath: The source file path, relative to the share root.
    ///   - destinationPath: The destination file path, relative to the share root.
    ///   - overwrite: A Boolean value indicating whether to replace an existing destination file.
    /// - Throws: ``SMBFileTransferErrors``, ``SMBError``, ``SMBMisuseError/clientUsedAfterClosing``, or
    /// `CancellationError`.
    func copyFile(from sourcePath: String, to destinationPath: String, overwrite: Bool = false) async throws {
        let progress: TransferProgress = { _, _, _, _ in true }
        try await copyFile(from: sourcePath, to: destinationPath, overwrite: overwrite, continuation: progress)
    }

    /// Copies a file on the share using server-side copy, reporting progress.
    ///
    /// Behaves like ``copyFile(from:to:overwrite:)``. The server copies the file in requests of up to its advertised
    /// chunk limits (typically a few megabytes), and `continuation` is called after each one. The copy waits for it to
    /// return before it sends the next request. Return `true` to continue, or `false` to stop the copy, which throws
    /// ``SMBFileTransferErrors/transferCancelled``; the destination is then removed if the copy created it, and left
    /// partially written if it replaced an existing file.
    ///
    /// - Parameters:
    ///   - sourcePath: The source file path, relative to the share root.
    ///   - destinationPath: The destination file path, relative to the share root.
    ///   - overwrite: A Boolean value indicating whether to replace an existing destination file.
    ///   - continuation: A progress closure; see ``SMBClient/TransferProgress``. The total is the size of the source.
    /// - Throws: ``SMBFileTransferErrors``, ``SMBError``, ``SMBMisuseError/clientUsedAfterClosing``, or
    /// `CancellationError`.
    func copyFile(
        from sourcePath: String,
        to destinationPath: String,
        overwrite: Bool = false,
        continuation: @escaping TransferProgress
    ) async throws {
        try await self.withOperation {
            let sourcePath = try self.validatePath(sourcePath, operation: "SMBClient.copyFile")
            let destinationPath = try self.validatePath(destinationPath, operation: "SMBClient.copyFile")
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
}

extension SMBClient {
    /// The block size used without ``SMBConfiguration/blockSize``, before clamping it to what the server accepts.
    static let defaultBlockSize: FileSize = 2 * 1024 * 1024

    /// Clamps a preferred read block size (or the connection default) to ``maxReadSize``.
    func clampedReadBlockSize(_ preferredBlockSize: FileSize?) -> FileSize {
        clampedBlockSize(preferredBlockSize, serverMaximum: maxReadSize)
    }

    /// Clamps a preferred write block size (or the connection default) to ``maxWriteSize``.
    func clampedWriteBlockSize(_ preferredBlockSize: FileSize?) -> FileSize {
        clampedBlockSize(preferredBlockSize, serverMaximum: maxWriteSize)
    }

    /// Clamps a preferred block size to a server maximum.
    private func clampedBlockSize(_ preferredBlockSize: FileSize?, serverMaximum: FileSize) -> FileSize {
        let blockSize = preferredBlockSize ?? configuration.blockSize ?? Self.defaultBlockSize
        precondition(blockSize > 0, "blockSize must be greater than zero")
        return max(1, min(blockSize, serverMaximum))
    }
}
