import Foundation

extension Bridge {
    // MARK: - Renaming

    /// Renames or moves an entry. A link is renamed itself, and not what it leads to.
    ///
    /// With `replacesExisting`, the server replaces a file that exists at `newPath`, in one step: other clients find
    /// either file there, though Samba now and then answers one that opens it just then that there is none. It refuses
    /// to replace a directory or a file that is open, usually with `STATUS_ACCESS_DENIED`. Both entries then stay as
    /// they were.
    static func rename(
        context: Context,
        oldPath: String,
        newPath: String,
        replacesExisting: Bool = false
    ) async throws {
        try await perform(context: context) {
            try _setName(
                context: context,
                opening: OpenRequest(path: oldPath, access: [.delete, .readAttributes], options: .openReparsePoint),
                as: .rename,
                newPath: newPath,
                replacesExisting: replacesExisting,
                operation: "rename"
            )
        }
    }

    /// Opens an item and gives it the name at `newPath`: instead of the one it has with
    /// ``FileInformation/rename``, or besides it with ``FileInformation/link``. Must run alone on the context queue.
    static func _setName(
        context: Context,
        opening open: OpenRequest,
        as information: FileInformation,
        newPath: String,
        replacesExisting: Bool,
        operation: String
    ) throws {
        try runFollowingLinksToParent(context: context, of: newPath, operation: operation) { newPath in
            let name = nameInformation(newPath: newPath, replacesExisting: replacesExisting)
            try runFollowingLinks(path: open.path) { path in
                var open = open
                open.path = path
                let compound = try Compound(context: context, operation: operation, opening: open)
                try compound.set(.file(information), to: name)
                try compound.close()
                return (compound, {
                })
            }
        }
    }

    /// Encodes `FileRenameInformation` (MS-FSCC 2.4.42.2) or `FileLinkInformation`, which has the same layout.
    private static func nameInformation(newPath: String, replacesExisting: Bool) -> Data {
        let separator = UInt16(UInt8(ascii: "/"))
        let name = newPath.utf16.map { $0 == separator ? UInt16(UInt8(ascii: "\\")) : $0 }
        var information = Data([replacesExisting ? 1 : 0])
        // Reserved, and a root directory, which is always zero.
        information.append(Data(count: 15))
        information.appendLittleEndian(UInt32(name.count * 2))
        for codeUnit in name {
            information.appendLittleEndian(codeUnit)
        }
        // The least a server takes, for a name of one character.
        information.append(Data(count: max(24 - information.count, 0)))
        return information
    }
}
