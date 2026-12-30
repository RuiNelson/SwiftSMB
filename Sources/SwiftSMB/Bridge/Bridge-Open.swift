#if canImport(Android)
    import Android
#endif
import Foundation
import SMB2
import SMB2.Raw

// Opening files. libsmb2's own open always shares a file for reading and writing, and nothing else, and its answer is
// only a handle, so files are opened with the raw command instead.

extension Bridge {
    // MARK: - Links

    /// A symbolic link that stopped an open, which the server leaves to the client to follow (MS-SMB2 2.2.2.2.1).
    struct LinkOnPath: Equatable, Sendable {
        /// Where the link leads: from the directory it is in, unless ``isAbsolute``.
        let target: String
        /// Whether ``target`` is a path of the server's own, such as `\??\C:\Data`. Nothing tells which share, if any,
        /// has it.
        let isAbsolute: Bool
        /// How many UTF-16 code units at the end of the path the server has not looked at.
        let unresolvedLength: Int

        /// Returns the path that leads past the link on `path`, or `nil` if it is out of the share.
        func resolve(_ path: String) -> String? {
            let units = Array(path.utf16)
            guard !isAbsolute, unresolvedLength <= units.count else { return nil }
            let resolved = units.dropLast(unresolvedLength)
            let linkStart = resolved.lastIndex(of: UInt16(UInt8(ascii: "/"))).map { $0 + 1 } ?? 0
            // The stream asked for is one of the target's. Samba does not count it when the link is the last component.
            let linkEnd = resolved[linkStart...].firstIndex(of: UInt16(UInt8(ascii: ":"))) ?? resolved.endIndex
            let followed = String(decoding: units[..<linkStart], as: UTF16.self)
                + target
                + String(decoding: units[linkEnd...], as: UTF16.self)

            // Servers take no `..`. The separators are found byte by byte: one before a combining mark is part of one
            // `Character` with it.
            var components: [Substring] = []
            for component in followed.utf8.split(separator: UInt8(ascii: "/")).map(Substring.init)
                where component != "." {
                guard component == ".." else {
                    components.append(component)
                    continue
                }
                guard components.popLast() != nil else { return nil }
            }
            return components.joined(separator: "/")
        }
    }

    /// The path of an operation, as the links on it that the server leaves to the client are followed.
    private struct LinkTrail {
        /// The most links followed, so that links that lead to one another end.
        private static let maximumLinkCount = 8

        private(set) var path: String
        /// Whether a link at the end of the path is followed too.
        let followsLastLink: Bool
        private var linkCount = 0

        init(path: String, followsLastLink: Bool) {
            self.path = path
            self.followsLastLink = followsLastLink
        }

        /// Moves on past `link`, which made an operation fail with `error`.
        mutating func follow(_ link: LinkOnPath, after error: any Error, operation: String) throws {
            guard followsLastLink || link.unresolvedLength > 0 else { throw error }
            guard let resolved = link.resolve(path) else {
                throw SMBError.fromStatus(
                    .stoppedOnSymlink,
                    operation: operation,
                    message: "A symbolic link on the path leads out of the share, to '\(link.target)'"
                )
            }
            linkCount += 1
            guard linkCount <= Self.maximumLinkCount else {
                throw SMBError.fromStatus(
                    .stoppedOnSymlink,
                    operation: operation,
                    message: "Too many symbolic links on the path"
                )
            }
            path = resolved
        }
    }

    /// Runs a compound about the item at a path, following the links that the server does not follow itself. Must run
    /// alone on the context queue.
    ///
    /// - Parameters:
    ///   - followsLastLink: Whether a link at the end of the path is followed too. Otherwise it is an error.
    ///   - onLastLink: Called when a link at the end of the path is followed.
    ///   - build: Makes the compound for a path, and the closure that gives the answer once it has finished.
    static func runFollowingLinks<Value>(
        path: String,
        followsLastLink: Bool = true,
        onLastLink: () -> Void = {
        },
        _ build: (_ path: String) throws -> (compound: Compound, answer: () throws -> Value)
    ) throws -> Value {
        var trail = LinkTrail(path: path, followsLastLink: followsLastLink)
        while true {
            let (compound, answer) = try build(trail.path)
            do {
                try compound.run()
                return try answer()
            }
            catch {
                guard let link = compound.linkOnPath else { throw error }
                try trail.follow(link, after: error, operation: compound.operation)
                if link.unresolvedLength == 0 {
                    onLastLink()
                }
            }
        }
    }

    /// Runs an operation that gives an item the name at `path`, following the links on the way there that the server
    /// does not follow itself. A link at the end of the path is not one of them. Must run alone on the context queue.
    ///
    /// The server does not say which link stopped a new name: Samba answers that there is no such directory. So when
    /// `body` fails like that, the directory is opened to find where it is, and `body` runs again if links lead there.
    /// It must have changed nothing when it fails.
    ///
    /// - Parameters:
    ///   - operation: The operation reported in the errors.
    ///   - body: Gives the item the name at the path it receives.
    static func runFollowingLinksToParent(
        context: Context,
        of path: String,
        operation: String,
        _ body: (_ path: String) throws -> Void
    ) throws {
        do {
            try body(path)
        }
        catch let error as SMBError where [.objectPathNotFound, .stoppedOnSymlink].contains(error.ntStatus) {
            // Byte by byte: a separator before a combining mark is part of one `Character` with it.
            guard let nameStart = path.utf8.lastIndex(of: UInt8(ascii: "/")) else { throw error }
            let parent = String(path[..<nameStart])
            let target = try _followLinks(context: context, path: parent, operation: operation)
            guard !target.utf8.elementsEqual(parent.utf8) else { throw error }
            let name = path[path.utf8.index(after: nameStart)...]
            try body(target.isEmpty ? String(name) : "\(target)/\(name)")
        }
    }

    /// Returns the path that the links on `path` lead to, also if nothing is there. Without links it is `path`.
    private static func _followLinks(context: Context, path: String, operation: String) throws -> String {
        var target = path
        do {
            try runFollowingLinks(path: path) { path in
                target = path
                let compound = try Compound(
                    context: context,
                    operation: operation,
                    opening: OpenRequest(path: path, access: .readAttributes)
                )
                try compound.close()
                return (compound, {
                })
            }
        }
        catch let error as SMBError where error.isNotFound {
        }
        return target
    }

    /// What came of a compound that may meet a link.
    private enum LinkedAnswer<Value: Sendable>: Sendable {
        case answer(Value)
        case stopped(LinkOnPath, any Error, operation: String)
    }

    /// Like ``ask(context:requestCount:byteCount:build:)``, for the item at a path, following the links that the server
    /// does not follow itself.
    ///
    /// - Parameters:
    ///   - followsLastLink: Whether a link at the end of the path is followed too. Otherwise it is an error.
    ///   - build: Makes the compound for a path, and the closure that gives the answer once it has finished.
    static func ask<Value: Sendable>(
        context: Context,
        path: String,
        followsLastLink: Bool = true,
        requestCount: Int,
        build: @escaping @Sendable (Context, _ path: String) throws
            -> (compound: Compound, answer: () throws -> Value)
    ) async throws -> Value {
        var trail = LinkTrail(path: path, followsLastLink: followsLastLink)
        while true {
            let path = trail.path
            let answer: LinkedAnswer<Value> = try await performOverlapped(
                context: context,
                pduCount: requestCount,
                isWithdrawable: false
            ) { context, call in
                let (compound, answer) = try build(context, path)
                compound.send { error in
                    if let error, let link = compound.linkOnPath {
                        call.resolve(.success(.stopped(link, error, operation: compound.operation)))
                        return
                    }
                    call.resolve(Result {
                        if let error {
                            throw error
                        }
                        return try .answer(answer())
                    })
                }
            }
            switch answer {
            case let .answer(value):
                return value
            case let .stopped(link, error, operation):
                try trail.follow(link, after: error, operation: operation)
            }
        }
    }

    // MARK: - Files

    /// Opens or creates a file. Must run alone on the context queue.
    static func _open(
        context: Context,
        path: String,
        flags: OpenFlags = OpenFlags(),
        sharing: ShareAccess = [.read, .write],
        opLockLevel: OpLockLevel = .none,
        leaseState: LeaseState = [],
        leaseKey: Data? = nil
    ) throws -> FileHandle {
        let operation = "openFile"
        var open = OpenRequest(path: path, flags: flags, sharing: sharing)
        open.opLockLevel = opLockLevel
        if opLockLevel == .lease, let leaseKey {
            guard let key = LeaseKey(leaseKey) else {
                throw SMBError.posix(
                    code: POSIXErrorCode.EINVAL.rawValue,
                    operation: operation,
                    message: "Lease key must contain exactly 16 bytes"
                )
            }
            if !leaseState.isEmpty {
                open.contexts.append(.lease(leaseState, key: key))
            }
        }

        var isLinkTarget = false
        var fileID = try runFollowingLinks(path: path, onLastLink: { isLinkTarget = true }) { [open] path in
            var open = open
            open.path = path
            let compound = Compound(context: context, operation: operation)
            return try (compound, compound.open(open).get)
        }.fileID.raw
        guard let raw = smb2_fh_from_file_id(context.raw, &fileID) else {
            throw SMBError.unknown(operation: operation, message: "Out of memory for a file handle")
        }
        let file = FileHandle(
            raw: raw,
            appendsWrites: flags.options.contains(.append),
            isLinkTarget: isLinkTarget
        )
        context.fileHandles[ObjectIdentifier(file)] = file
        return file
    }

    /// Opens or creates a file and returns a file handle.
    ///
    /// - Parameters:
    ///   - path: The path of the file. A stream of it follows a `:`.
    ///   - sharing: What other opens of the file may do while this one lasts.
    ///   - opLockLevel: The oplock to request, or ``OpLockLevel/lease`` for the lease that the last two parameters
    /// describe.
    static func open(
        context: Context,
        path: String,
        flags: OpenFlags = OpenFlags(),
        sharing: ShareAccess = [.read, .write],
        opLockLevel: OpLockLevel = .none,
        leaseState: LeaseState = [],
        leaseKey: Data? = nil
    ) async throws -> FileHandle {
        try await perform(context: context) {
            try _open(
                context: context,
                path: path,
                flags: flags,
                sharing: sharing,
                opLockLevel: opLockLevel,
                leaseState: leaseState,
                leaseKey: leaseKey
            )
        }
    }
}

extension Bridge {
    // MARK: - Reading Without an Open File

    /// Part of a file, and what the file was when it was read.
    struct FilePart: Sendable {
        /// The bytes, or `nil` if the server opens the file but does not read it in the same request.
        let data: Data?
        let version: FileVersion
        /// Whether ``data`` ends where the file does.
        let isAtEnd: Bool
    }

    /// Reads up to `count` bytes of a file at `offset`, in one round trip that also opens and closes it.
    ///
    /// Links that the server leaves to the client are not followed.
    static func readPart(
        context: Context,
        path: String,
        offset: FileOffset,
        count: Int
    ) async throws -> FilePart {
        try await ask(context: context, requestCount: 3, byteCount: count) { context in
            let compound = Compound(context: context, operation: "loadFile")
            // The file is open for no time at all, so a rename or a delete by others need not fail for it, nor it for
            // theirs. ``FilePart/version`` tells whether the next part is of another file.
            let opened = try compound.open(OpenRequest(path: path, flags: OpenFlags(), sharing: .all))
            let length = min(count, context.maximumReadLength(reserving: 2))
            let read = try compound.read(at: offset, count: length, isRequired: false)
            try compound.close()
            return (compound, {
                let version = try opened.get().version
                let data = try? read.get()
                let end = offset + FileOffset(data?.count ?? 0)
                // A read that went past the size of the file, and still came short, found the end as well.
                let isAtEnd = data.map { end == version.size || (end > version.size && $0.count < length) } ?? false
                return FilePart(data: data, version: version, isAtEnd: isAtEnd)
            })
        }
    }
}

// MARK: - Decoding

extension Bridge.LinkOnPath {
    /// Decodes the data of a `STATUS_STOPPED_ON_SYMLINK` error.
    ///
    /// - Parameter isInErrorContext: Whether the data is in an error context, as it is from SMB 3.1.1 on.
    init(_ reply: Bridge.ReplyReader, isInErrorContext: Bool) throws {
        // The length and the ID of the error context.
        let start = isInErrorContext ? 8 : 0
        let errorTag: UInt32 = 0x4C4D_5953
        let symbolicLinkTag: UInt32 = 0xA000_000C
        guard try reply.integer(at: start + 4) == errorTag, try reply.integer(at: start + 8) == symbolicLinkTag else {
            throw reply.malformed("Server stopped on a link without describing it")
        }
        unresolvedLength = try Int(reply.integer(at: start + 14, as: UInt16.self)) / 2
        target = try reply.path(
            at: start + 28 + Int(reply.integer(at: start + 16, as: UInt16.self)),
            byteCount: Int(reply.integer(at: start + 18, as: UInt16.self))
        )
        let isRelative = try reply.integer(at: start + 24, as: UInt32.self) & 1 != 0
        isAbsolute = !isRelative
    }
}

// MARK: - Encoding

extension Bridge.OpenRequest {
    /// Creates the request that opens a file, or a directory with ``Bridge/OpenOptions/directory``, as `flags` say.
    init(path: String, flags: Bridge.OpenFlags, sharing: Bridge.ShareAccess) {
        let options = flags.options
        var access: Bridge.AccessRights = []
        if flags.accessMode != .writeOnly {
            access.formUnion([.readData, .readExtendedAttributes, .readAttributes])
        }
        if flags.accessMode != .readOnly {
            access.formUnion([.writeData, .writeExtendedAttributes, .writeAttributes])
        }
        var createOptions: Bridge.CreateOptions = options.contains(.directory) ? .directoryFile : .nonDirectoryFile
        if options.contains(.synchronous) {
            access.insert(.synchronize)
            createOptions.insert(.noIntermediateBuffering)
        }

        self.init(path: path, access: access, sharing: sharing, options: createOptions)
        disposition = switch (options.contains(.create), options.contains(.truncate)) {
        case (true, _) where options.contains(.exclusive): .createNew
        case (true, true): .createOrTruncate
        case (true, false): .openOrCreate
        case (false, true): .truncateExisting
        case (false, false): .openExisting
        }
    }
}

extension Bridge.CreateContext {
    /// Asks for a lease (MS-SMB2 2.2.13.2.8).
    static func lease(_ state: Bridge.LeaseState, key: Bridge.LeaseKey) -> Self {
        var data = key.bytes
        data.appendLittleEndian(state.rawValue)
        // The flags, and a duration that the server ignores.
        data.append(Data(count: 12))
        return Self(name: .lease, data: data)
    }
}
