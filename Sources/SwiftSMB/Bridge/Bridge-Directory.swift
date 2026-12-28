import Foundation

// Listing directories. libsmb2's own listing hands over nothing before it has read the whole directory, one request of
// 64 KiB at a time, and keeps dates to the microsecond. This one reads entries as they are asked for.

extension Bridge {
    // MARK: - Types

    /// An entry of a directory.
    struct DirectoryEntry: Equatable, Sendable {
        let name: String
        let stat: Stat
    }

    /// An open directory, with the entries read from it so far.
    ///
    /// The directory stays open on the server until everything was read. The entries stay here, so that the position
    /// can move back, as it does without asking the server.
    final class DirectoryHandle: Sendable {
        struct State: Sendable {
            fileprivate(set) var entries: [DirectoryEntry] = []
            /// The index of the next entry to return.
            var position = 0
            /// The directory on the server, or `nil` once there is nothing more to read.
            fileprivate(set) var fileID: FileID?
            fileprivate var isClosed = false
        }

        /// What the names of the entries match.
        let pattern: String
        private let state: Protected<State>

        init(fileID: FileID?, pattern: String = "*") {
            self.pattern = pattern
            state = Protected(
                State(fileID: fileID),
                label: "com.ruinelson.SwiftSMB.bridge.directory"
            )
        }

        /// Runs `body` on the entries and the position, or reports misuse if the directory is closed.
        func withState<Value: Sendable>(_ body: @Sendable (inout State) -> Value) throws -> Value {
            let value = state.withLock { state in
                state.isClosed ? nil : body(&state)
            }
            guard let value else {
                throw SMBMisuseError.directoryUsedAfterClosing
            }
            return value
        }

        /// Closes the directory, and returns what is left to close on the server.
        fileprivate func close() -> FileID? {
            state.withLock { state in
                defer { state = State(isClosed: true) }
                return state.fileID
            }
        }

        /// Keeps the entries of `pages`, which were asked for together, in order.
        ///
        /// - Returns: The directory, to close it on the server, if those were the last entries.
        fileprivate func receive(_ pages: [Compound.Answer<[DirectoryEntry]?>]) throws -> FileID? {
            var received: [DirectoryEntry] = []
            var isAtEnd = false
            for (index, page) in pages.enumerated() {
                let entries: [DirectoryEntry]?
                do {
                    entries = try page.get()
                }
                catch {
                    guard index > 0 else { throw error }
                    // Asking again tells whether it is the directory or the asking for two pages that failed.
                    break
                }
                guard let entries else {
                    isAtEnd = true
                    break
                }
                received += entries
            }
            return state.withLock { [received, isAtEnd] state in
                guard !state.isClosed else { return nil }
                state.entries += received
                guard isAtEnd else { return nil }
                defer { state.fileID = nil }
                return state.fileID
            }
        }
    }

    // MARK: - Opening and Closing

    /// Opens a directory and reads its first entries, in one round trip.
    ///
    /// - Parameter pattern: What the names of the entries must match, with `*` for any characters and `?` for one.
    static func openDir(context: Context, path: String, pattern: String = "*") async throws -> DirectoryHandle {
        try await ask(context: context, requestCount: 3) { context in
            let compound = Compound(context: context, operation: "openDirectory")
            let opened = try compound.open(OpenRequest(
                path: path,
                access: [.readData, .readAttributes],
                options: .directoryFile
            ))
            // Short pages, so that the first entries come soon. The second one tells that a small directory is over.
            let pages = try compound.queryDirectoryPages(matching: pattern, count: 2, credits: 2)
            return (compound, {
                let fileID = try opened.get().fileID
                let directory = DirectoryHandle(fileID: fileID, pattern: pattern)
                do {
                    if let finished = try directory.receive(pages) {
                        closeInBackground(context: context, fileID: finished)
                    }
                }
                catch {
                    closeInBackground(context: context, fileID: fileID)
                    throw error
                }
                return directory
            })
        }
    }

    /// Closes a directory. An error of the server is ignored: a directory that was only read has nothing to lose.
    static func closeDir(context: Context, directory: DirectoryHandle) async {
        guard let fileID = directory.close() else { return }
        try? await ask(context: context, requestCount: 1) { context in
            let compound = Compound(context: context, operation: "closeDirectory", fileID: fileID)
            try compound.close()
            return (compound, {
            })
        }
    }

    /// Closes a directory without waiting. Used from `deinit`, which cannot await.
    static func closeDirInBackground(context: Context, directory: DirectoryHandle) {
        if let fileID = directory.close() {
            closeInBackground(context: context, fileID: fileID)
        }
    }

    /// Closes something open on the server without waiting. Requests made meanwhile overlap it.
    private static func closeInBackground(context: Context, fileID: FileID) {
        context.enqueueOverlapped(UnattendedRequest { context, completion in
            let compound = Compound(context: context, operation: "close", fileID: fileID)
            try compound.close()
            compound.send { _ in completion() }
        })
    }

    // MARK: - Reading

    /// Runs `body` on the entries read so far. While it returns `nil`, for want of entries, reads more of them and runs
    /// it again, until there are no more.
    private static func withEntries<Value: Sendable>(
        of directory: DirectoryHandle,
        context: Context,
        _ body: @escaping @Sendable (inout DirectoryHandle.State) -> Value?
    ) async throws -> Value? {
        while true {
            let (value, count, isAtEnd) = try directory.withState { state in
                (body(&state), state.entries.count, state.fileID == nil)
            }
            if value != nil || isAtEnd {
                return value
            }
            try await readPages(context: context, directory: directory, after: count)
        }
    }

    /// Reads more entries of a directory, unless it already has others than the first `count`: tasks that read the same
    /// directory find out at the same time that they need more.
    private static func readPages(context: Context, directory: DirectoryHandle, after count: Int) async throws {
        try await perform(context: context) {
            let fileID = try directory.withState { $0.entries.count == count ? $0.fileID : nil }
            guard let fileID else { return }
            let compound = Compound(context: context, operation: "readDirectory", fileID: fileID)
            // Nothing else is under way, so all the credits are for these.
            let credits = max(context.availableCredits, 1)
            let pages = try compound.queryDirectoryPages(
                matching: directory.pattern,
                count: min(credits, 2),
                credits: credits
            )
            try compound.run()
            if let finished = try directory.receive(pages) {
                closeInBackground(context: context, fileID: finished)
            }
        }
    }

    /// Returns the next entry of a directory, or `nil` after the last one.
    static func readDir(context: Context, directory: DirectoryHandle) async throws -> DirectoryEntry? {
        try await withEntries(of: directory, context: context) { state in
            guard state.position < state.entries.count else { return nil }
            defer { state.position += 1 }
            return state.entries[state.position]
        }
    }

    /// Returns the next entries of a directory, as many as there are without asking the server again, or none after the
    /// last one.
    static func readDirEntries(context: Context, directory: DirectoryHandle) async throws -> [DirectoryEntry] {
        try await withEntries(of: directory, context: context) { state in
            guard state.position < state.entries.count else { return nil }
            defer { state.position = state.entries.count }
            return Array(state.entries[state.position...])
        } ?? []
    }

    /// Moves a directory to the entry at `location`, or past the last one if there are fewer.
    static func seekDir(context: Context, directory: DirectoryHandle, location: Int) async throws {
        guard location >= 0 else {
            throw SMBError.posix(
                code: POSIXErrorCode.EINVAL.rawValue,
                operation: "seekDirectory",
                message: "Directory position must not be negative"
            )
        }
        _ = try await withEntries(of: directory, context: context) { state in
            state.position = min(location, state.entries.count)
            return location <= state.entries.count ? () : nil
        }
    }
}

private extension Bridge.Compound {
    /// Asks for the next entries of the directory in `count` pages, as long as `credits` pay for, up to 1 MiB each,
    /// which is some eight thousand entries.
    func queryDirectoryPages(
        matching pattern: String,
        count: Int,
        credits: Int
    ) throws -> [Answer<[Bridge.DirectoryEntry]?>] {
        let length = min(context.maximumQueryLength(count: count, credits: credits), 1 << 20)
        return try (0 ..< count).map { _ in
            try queryDirectory(matching: pattern, maximumLength: length, isRequired: false)
        }
    }
}

// MARK: - Decoding

extension Bridge.DirectoryEntry {
    /// The length of an entry without its name.
    private static let fixedLength = 80

    /// Decodes a page of `FileIDFullDirectoryInformation` entries (MS-FSCC 2.4.18).
    static func decode(_ reply: Bridge.ReplyReader) throws -> [Self] {
        var entries: [Self] = []
        try reply.forEachEntry(minimumLength: fixedLength) { offset in
            let attributes = try Bridge.FileAttributes(rawValue: reply.integer(at: offset + 56))
            try entries.append(Self(
                name: reply.string(at: offset + fixedLength, byteCount: reply.length(at: offset + 60)),
                stat: Bridge.Stat(
                    attributes: attributes,
                    // A reparse point has its tag where other items have the size of their extended attributes.
                    reparseTag: attributes.contains(.reparsePoint) ? reply.integer(at: offset + 64) : 0,
                    inode: reply.integer(at: offset + 72),
                    size: reply.integer(at: offset + 40),
                    creationTime: Bridge.FileTime(rawValue: reply.integer(at: offset + 8)),
                    accessTime: Bridge.FileTime(rawValue: reply.integer(at: offset + 16)),
                    modificationTime: Bridge.FileTime(rawValue: reply.integer(at: offset + 24)),
                    changeTime: Bridge.FileTime(rawValue: reply.integer(at: offset + 32))
                )
            ))
        }
        return entries
    }
}
