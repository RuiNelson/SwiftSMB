#if canImport(Android)
    import Android
#endif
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

    /// What the server answers when it is asked for the next entries of a directory.
    enum DirectoryPage: Sendable {
        case entries([DirectoryEntry])
        case end
    }

    /// An open directory, with the entries read from it so far.
    ///
    /// The entries stay here, so that the position can move back, as it does without asking the server.
    final class DirectoryHandle: Sendable {
        struct State: Sendable {
            fileprivate(set) var entries: [DirectoryEntry] = []
            /// The index of the next entry to return.
            var position = 0
            /// Whether the server has no more entries.
            fileprivate(set) var isAtEnd = false
            fileprivate var isClosed = false
        }

        /// The directory on the server, which stays open there until the handle is closed.
        let fileID: FileID
        /// What the names of the entries match.
        let pattern: String
        private let state = Protected(State(), label: "com.ruinelson.SwiftSMB.bridge.directory")

        init(fileID: FileID, pattern: String = "*") {
            self.fileID = fileID
            self.pattern = pattern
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

        /// Marks the directory closed. Returns whether it was open.
        fileprivate func close() -> Bool {
            state.withLock { state in
                defer { state = State(isClosed: true) }
                return !state.isClosed
            }
        }

        /// Keeps the entries of `pages`, which were asked for together, in order.
        func receive(_ pages: [Compound.Answer<DirectoryPage>]) throws {
            var page = try pages.first?.get()
            var remaining = pages.dropFirst()
            while case let .entries(entries) = page {
                state.withLock { $0.entries += entries }
                do {
                    page = try remaining.popFirst()?.get()
                }
                catch let error as SMBError where error.ntStatus == .invalidNetworkResponse {
                    // The server is past these entries already: asking again would leave them out without a word.
                    throw error
                }
                catch {
                    // Asking again tells whether it failed for being asked together with another.
                    page = nil
                }
            }
            if case .end = page {
                state.withLock { $0.isAtEnd = true }
            }
        }
    }

    // MARK: - Opening and Closing

    private static func directoryRequest(path: String) -> OpenRequest {
        OpenRequest(path: path, access: [.readData, .readAttributes], options: .directoryFile)
    }

    /// Lists a directory in one round trip that also opens and closes it.
    ///
    /// - Parameter pattern: What the names of the entries must match, with `*` for any characters and `?` for one.
    /// - Returns: The entries, or `nil` if there are more than fit: some thousand of them.
    static func listDir(context: Context, path: String, pattern: String = "*") async throws -> [DirectoryEntry]? {
        try await ask(context: context, path: path, requestCount: 4) { context, path in
            let compound = try Compound(
                context: context,
                operation: "listDirectory",
                opening: directoryRequest(path: path)
            )
            let pages = try compound.queryDirectoryPages(matching: pattern, count: 2, credits: 2)
            try compound.close()
            return (compound, {
                guard case let .entries(entries) = try pages[0].get() else { return [] }
                guard case .end = try? pages[1].get() else { return nil }
                return entries
            })
        }
    }

    /// Opens a directory and reads its first entries, in one round trip.
    ///
    /// - Parameter pattern: What the names of the entries must match, with `*` for any characters and `?` for one.
    static func openDir(context: Context, path: String, pattern: String = "*") async throws -> DirectoryHandle {
        let (directory, failure) = try await ask(context: context, path: path, requestCount: 3) { context, path in
            let compound = Compound(context: context, operation: "openDirectory")
            let opened = try compound.open(directoryRequest(path: path))
            // Short pages, so that the first entries come soon.
            let pages = try compound.queryDirectoryPages(matching: pattern, count: 2, credits: 2)
            return (compound, { () throws -> (DirectoryHandle, any Error?) in
                let directory = try DirectoryHandle(fileID: opened.get().fileID, pattern: pattern)
                do {
                    try directory.receive(pages)
                    return (directory, nil)
                }
                catch {
                    return (directory, error)
                }
            })
        }
        if let failure {
            await closeDir(context: context, directory: directory)
            throw failure
        }
        return directory
    }

    private static func closeCompound(context: Context, directory: DirectoryHandle) throws -> Compound {
        let compound = Compound(context: context, operation: "closeDirectory", fileID: directory.fileID)
        try compound.close()
        return compound
    }

    /// Closes a directory. An error of the server is ignored: a directory that was only read has nothing to lose.
    static func closeDir(context: Context, directory: DirectoryHandle) async {
        guard directory.close() else { return }
        try? await ask(context: context, requestCount: 1) { context in
            try (closeCompound(context: context, directory: directory), {
            })
        }
    }

    /// Closes a directory without waiting. Used from `deinit`, which cannot await.
    static func closeDirInBackground(context: Context, directory: DirectoryHandle) {
        guard directory.close() else { return }
        performInBackground(context: context) {
            guard context.isAlive else { return }
            try? closeCompound(context: context, directory: directory).run()
        }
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
                (body(&state), state.entries.count, state.isAtEnd)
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
            guard try directory.withState({ $0.entries.count == count && !$0.isAtEnd }) else { return }
            let compound = Compound(context: context, operation: "readDirectory", fileID: directory.fileID)
            // Nothing else is under way, so all the credits are for these.
            let credits = max(context.availableCredits, 1)
            let pages = try compound.queryDirectoryPages(
                matching: directory.pattern,
                count: min(credits, 2),
                credits: credits
            )
            try compound.run()
            try directory.receive(pages)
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
    ) throws -> [Answer<Bridge.DirectoryPage>] {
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
    ///
    /// Names become part of paths, so one that could lead anywhere but to an entry of the directory is an error.
    static func decode(_ reply: Bridge.ReplyReader) throws -> [Self] {
        var entries: [Self] = []
        try reply.forEachEntry(minimumLength: fixedLength) { offset in
            let attributes = try Bridge.FileAttributes(rawValue: reply.integer(at: offset + 56))
            let name = try reply.string(at: offset + fixedLength, byteCount: reply.length(at: offset + 60))
            guard isSingleComponent(name) else {
                throw reply.malformed("Server returned a directory entry with an invalid name")
            }
            try entries.append(Self(
                name: name,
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

    /// Whether `name` is one component of a path, `.` and `..` included, which servers list too.
    private static func isSingleComponent(_ name: String) -> Bool {
        // Byte by byte: a separator before a combining mark is part of one `Character` with it.
        !name.isEmpty && !name.utf8.contains { byte in
            byte == UInt8(ascii: "/") || byte == UInt8(ascii: "\\") || byte == 0
        }
    }
}
