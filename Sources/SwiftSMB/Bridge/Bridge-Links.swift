#if canImport(Android)
    import Android
#endif
import Foundation
import SMB2
import SMB2.Raw

extension Bridge {
    // MARK: - Symbolic Links

    /// Reads the destination path of a symbolic link.
    ///
    /// - Parameter bufferSize: The most bytes of it to return, in UTF-8.
    static func readLink(
        context: Context,
        path: String,
        bufferSize: Int = 16384
    ) async throws -> String {
        precondition(bufferSize > 0, "bufferSize must be greater than zero")
        let target = try await ask(context: context, path: path, requestCount: 3) { context, path in
            let compound = try Compound(
                context: context,
                operation: "readLink",
                opening: OpenRequest(path: path, access: .readAttributes, options: .openReparsePoint)
            )
            let target = try compound.control(.getReparsePoint, maximumLength: 16384, decode: decodeLinkTarget)
            try compound.close()
            return (compound, target.get)
        }
        return String(decoding: target.utf8.prefix(bufferSize), as: UTF8.self)
    }

    /// Decodes where a reparse point leads (MS-FSCC 2.1.2), as the server spells it.
    static func decodeLinkTarget(_ reply: ReplyReader) throws -> String {
        func name(pathBuffer: Int, at offset: Int) throws -> String {
            try reply.string(
                at: pathBuffer + Int(reply.integer(at: offset, as: UInt16.self)),
                byteCount: Int(reply.integer(at: offset + 2, as: UInt16.self))
            )
        }
        let tag = try reply.integer(at: 0, as: UInt32.self)
        switch tag {
        // A symbolic link, and a mount point, which has no flags before its names.
        case 0xA000_000C, 0xA000_0003:
            let pathBuffer = tag == 0xA000_000C ? 20 : 16
            // The name for people is optional.
            let printName = try name(pathBuffer: pathBuffer, at: 12)
            guard printName.isEmpty else { return printName }
            let substituteName = try name(pathBuffer: pathBuffer, at: 8)
            // A prefix for paths of the server's own, which means nothing elsewhere.
            let prefix = #"\??\"#
            return substituteName.hasPrefix(prefix) ? String(substituteName.dropFirst(prefix.count)) : substituteName
        // A symbolic link of WSL: a version, and the target in UTF-8.
        case 0xA000_001D:
            let length = try Int(reply.integer(at: 4, as: UInt16.self))
            return try String(decoding: reply.bytes(at: 12, count: length - 4), as: UTF8.self)
        default:
            throw SMBError.fromStatus(
                .notAReparsePoint,
                operation: reply.operation,
                message: "The item is a reparse point, but not a link"
            )
        }
    }

    private final class MakeLinkState: PendingOperationState {
        var status: Int32 = SMB2_STATUS_SUCCESS
        var isFinished = false
    }

    private static let makeLinkCallback: smb2_command_cb = { _, status, _, callbackData in
        guard let callbackData else { return }
        let state = Unmanaged<MakeLinkState>.fromOpaque(callbackData).takeUnretainedValue()
        state.finish(status)
    }

    private static func _makeLink(
        context: Context,
        path: String,
        destination: String,
        isDirectory: Bool,
        isAbsolute: Bool
    ) throws {
        try context.requireWritable(operation: "smb2_symlink")
        // The reparse data length is a 16-bit field holding 12 fixed bytes plus the substitute and print names, both
        // UTF-16. libsmb2 prefixes an absolute substitute name with `\??\` (4 more code units).
        let nameBytes = destination.utf16.count * 2
        guard 12 + 2 * nameBytes + 8 <= Int(UInt16.max) else {
            throw SMBError.posix(
                code: POSIXErrorCode.ENAMETOOLONG.rawValue,
                operation: "smb2_symlink",
                message: "Link destination is too long"
            )
        }

        var flags: UInt32 = 0
        if isDirectory {
            flags |= UInt32(SMB2_SYMLINK_DIRECTORY)
        }
        if isAbsolute {
            flags |= UInt32(SMB2_SYMLINK_ABSOLUTE)
        }

        let state = MakeLinkState()
        let callbackData = Unmanaged.passRetained(state).toOpaque()
        defer { releaseWhenFinished(state, callbackData) }
        let status = destination.withCString { targetPointer in
            path.withCString { linkPointer in
                smb2_symlink_async(context.raw, targetPointer, linkPointer, flags, makeLinkCallback, callbackData)
            }
        }
        guard status == 0 else {
            state.finish(status)
            throw SMBError.fromBridge(context, operation: "smb2_symlink", status: status)
        }
        try serviceUntilFinished(context: context, state: state)
        try check(state.status, context: context, operation: "smb2_symlink")
    }

    /// Creates a symbolic link at `path` pointing to `destination`.
    ///
    /// Windows symbolic links are typed: pass `isDirectory` when `destination` is a directory. A destination that
    /// starts with a drive letter or a path separator is taken as absolute, and `isAbsolute` forces it for any other.
    static func makeLink(
        context: Context,
        path: String,
        destination: String,
        isDirectory: Bool = false,
        isAbsolute: Bool = false
    ) async throws {
        try await perform(context: context) {
            try runFollowingLinksToParent(context: context, of: path, operation: "smb2_symlink") { path in
                try _makeLink(
                    context: context,
                    path: path,
                    destination: destination,
                    isDirectory: isDirectory,
                    isAbsolute: isAbsolute
                )
            }
        }
    }

    /// Creates a hard link at `newPath` to the file at `existingPath`, or to what that leads to if it is a link.
    static func makeHardLink(
        context: Context,
        existingPath: String,
        newPath: String
    ) async throws {
        let operation = "createHardLink"
        try await perform(context: context) {
            // The open only reads, so nothing else refuses the link on a snapshot.
            try context.requireWritable(operation: operation)
            try _setName(
                context: context,
                opening: OpenRequest(path: existingPath, access: .readAttributes),
                as: .link,
                newPath: newPath,
                replacesExisting: false,
                operation: operation
            )
        }
    }
}
