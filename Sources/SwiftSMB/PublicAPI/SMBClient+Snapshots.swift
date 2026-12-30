import Foundation

public extension SMBClient {
    /// Returns the snapshots that the server keeps of the share.
    ///
    /// - Returns: The snapshots, the newest first. None if the server keeps none, or can't tell.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` if the connection is closed, or ``SMBError``,
    /// also when the list is too long for the connection.
    func snapshots() async throws -> [SMBSnapshot] {
        try await self.withOperation {
            let names = try await Bridge.snapshotNames(context: requireContext())
            return names.compactMap(SMBSnapshot.init).sorted(by: >)
        }
    }

    /// Opens another connection to the same share, to read it as it was when a snapshot was taken.
    ///
    /// Everything that reads works as on any other client, at the paths of that moment. To bring a file back, read it
    /// from the new connection and write it to this one:
    ///
    /// ```swift
    /// if let snapshot = try await client.snapshots().first(where: { $0.date < yesterday }) {
    ///     let past = try await client.fork(at: snapshot)
    ///     let report = try await past.loadFile(path: "report.pdf")
    ///     try await client.dumpToFile(report, path: "report.pdf")
    ///     try await past.close()
    /// }
    /// ```
    ///
    /// What would change the share throws ``SMBError/InvalidArgumentReason/snapshotCannotChange`` and does nothing, and
    /// so does watching for changes.
    ///
    /// The connection is made as in ``fork()``, except that the new one has no cache. To give it one, attach a cache of
    /// its own: the files of the snapshot are not those that this connection reads at the same paths.
    ///
    /// - Parameter snapshot: One of the snapshots that ``snapshots()`` returned.
    /// - Returns: A new connection, whose ``snapshot`` is `snapshot`. Its forks read the same one.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` if this connection is closed, `CancellationError` when the
    /// task is cancelled, or ``SMBError`` if the new connection cannot be established or the server no longer has the
    /// snapshot.
    func fork(at snapshot: SMBSnapshot) async throws -> SMBClient {
        try await self.withOperation {
            let forked = try await connectAgain(snapshot: snapshot)
            do {
                // The server first hears of the snapshot when something is opened. Without this, one that is gone would
                // look like a share without files.
                _ = try await Bridge.fileStatistics(context: forked.requireContext(), path: "")
            }
            catch {
                try? await forked.close()
                throw error
            }
            return forked
        }
    }
}
