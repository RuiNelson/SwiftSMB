import Foundation

extension Bridge {
    // MARK: - Renaming

    /// Renames or moves an entry. A link is renamed itself, and not what it leads to.
    ///
    /// With `replacesExisting`, the server replaces a file that exists at `newPath`, in one step: other clients find
    /// either file there. It refuses to replace a directory or a file that is open, usually with
    /// `STATUS_ACCESS_DENIED`. Both entries then stay as they were.
    static func rename(
        context: Context,
        oldPath: String,
        newPath: String,
        replacesExisting: Bool = false
    ) async throws {
        let information = renameInformation(newPath: newPath, replacesExisting: replacesExisting)
        try await perform(context: context) {
            try runFollowingLinks(path: oldPath) { oldPath in
                let compound = try Compound(
                    context: context,
                    operation: "rename",
                    opening: OpenRequest(
                        path: oldPath,
                        access: [.delete, .readAttributes],
                        options: .openReparsePoint
                    )
                )
                try compound.set(.file(.rename), to: information)
                try compound.close()
                return (compound, {
                })
            }
        }
    }

    /// Encodes `FileRenameInformation` (MS-FSCC 2.4.42.2).
    private static func renameInformation(newPath: String, replacesExisting: Bool) -> Data {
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
