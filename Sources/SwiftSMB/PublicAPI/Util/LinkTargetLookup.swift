import PathWorks

extension SMBClient {
    /// The share-relative path to inspect to learn whether the target of a link is a directory, or `nil` when the
    /// target cannot be looked up through the share.
    ///
    /// A relative target is resolved against the directory that holds the link. An absolute target (one that starts
    /// with a separator, or any target when `isAbsolute` is set) is looked up from the share root. A drive-letter path
    /// names a volume on the server and cannot be reached through a share, and a relative target that climbs above the
    /// share root leaves it.
    ///
    /// A `..` leads to the parent of where a directory really is, which the path to it does not tell if there are links
    /// on it.
    ///
    /// - Parameters:
    ///   - target: The target the link will point to.
    ///   - linkPath: The validated, share-relative path of the link.
    ///   - isAbsolute: Whether the target is to be treated as an absolute path on the server.
    ///   - realPath: Returns the path of the directory at a path, without links. Only called before a `..`, once for
    /// each run of them.
    static func linkTargetLookupPath(
        target: String,
        linkPath: String,
        isAbsolute: Bool,
        realPath: (_ directory: String) async throws -> String
    ) async throws -> String? {
        // Byte by byte, here and below: a separator before a combining mark is part of one `Character` with it.
        let target = String(
            decoding: target.utf8.map { $0 == UInt8(ascii: "\\") ? UInt8(ascii: "/") : $0 },
            as: UTF8.self
        )

        let characters = Array(target.prefix(2))
        if characters.count == 2, characters[0].isLetter, characters[1] == ":" {
            return nil
        }

        func components(_ path: String) -> [Substring] {
            path.utf8.split(separator: UInt8(ascii: "/")).map(Substring.init)
        }

        let isRooted = target.utf8.first == UInt8(ascii: "/")
        var candidate = isAbsolute || isRooted ? [] : components(linkPath.removingLastPathComponent)
        var mayHaveLinks = true
        for component in components(target) where component != "." {
            guard component == ".." else {
                candidate.append(component)
                mayHaveLinks = true
                continue
            }
            if mayHaveLinks, !candidate.isEmpty {
                candidate = try await components(realPath(candidate.joined(separator: "/")))
                mayHaveLinks = false
            }
            // The parent of the root is the root itself, but only for a target that starts there.
            guard candidate.popLast() != nil || isRooted else { return nil }
        }
        return candidate.joined(separator: "/")
    }

    /// Best-effort check of whether the target of a link to be created is a directory.
    ///
    /// A target that does not exist, cannot be reached through the share, or cannot be inspected is reported as not
    /// being a directory, like a dangling link on a POSIX system.
    func linkTargetIsDirectory(target: String, linkPath: String, isAbsolute: Bool) async throws -> Bool {
        do {
            let lookupPath = try await Self.linkTargetLookupPath(
                target: target,
                linkPath: linkPath,
                isAbsolute: isAbsolute
            ) { directory in
                try await Bridge.realDirectoryPath(context: requireContext(), path: directory)
            }
            guard let lookupPath else { return false }

            // The server is asked, never the cache: the kind of the link stays what it is created with.
            guard let stat = try await statOnServer(path: lookupPath) else {
                return false
            }
            // A directory link reports as a link, with the directory attribute set.
            if stat.type == .directory || stat.attributes.contains(.directory) {
                return true
            }
            guard stat.type == .link else {
                return false
            }
            // A link of the other kind may lead to a directory all the same: Samba stores no directory links.
            let target = try await Bridge.fileStatistics(context: requireContext(), path: lookupPath)
            return SMBStat.NodeType(target.type) == .directory
        }
        catch is SMBError {
            return false
        }
    }
}
