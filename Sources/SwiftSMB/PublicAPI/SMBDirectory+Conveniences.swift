public extension SMBDirectory {
    /// Reads all remaining entries from the directory stream.
    ///
    /// - Returns: The remaining directory entries.
    /// - Throws: ``SMBMisuseError`` if the directory or client is closed, ``SMBError``, or `CancellationError` if the
    /// task is cancelled between two requests to the server.
    func readAll() async throws -> [SMBDirectoryEntry] {
        try await connection.withOperation {
            var entries: [SMBDirectoryEntry] = []
            while true {
                try Task.checkCancellation()
                let context = try connection.requireContext()
                let next = try await Bridge.readDirEntries(context: context, directory: requireHandle())
                guard !next.isEmpty else { return entries }
                entries += next.map { SMBDirectoryEntry($0, inDirectory: path) }
            }
        }
    }

    /// Returns a Boolean value indicating whether any of the remaining entries in the directory stream satisfies the
    /// given predicate.
    ///
    /// Like ``readAll()``, the method reads from the current position of the directory stream. It stops at the first
    /// entry that satisfies `predicate`, so the stream continues after that entry; otherwise the stream is exhausted.
    /// Use ``tell()`` and ``seek(to:)``, or ``rewind()``, to read the entries again.
    ///
    /// - Parameter predicate: A closure that takes a directory entry and returns whether it matches. It can suspend,
    /// for example to inspect the entry on the server; the method waits for it before reading the next entry.
    /// - Returns: `true` if an entry satisfies `predicate`; otherwise, `false`.
    /// - Throws: ``SMBError`` if the directory is closed, `CancellationError` if the task is cancelled between
    /// entries, or the error thrown by `predicate`.
    nonisolated(nonsending) func contains(
        where predicate: (SMBDirectoryEntry) async throws -> Bool
    ) async throws -> Bool {
        try await connection.withOperation {
            while true {
                try Task.checkCancellation()
                guard let entry = try await readNext() else { return false }
                if try await predicate(entry) {
                    return true
                }
            }
        }
    }
}
