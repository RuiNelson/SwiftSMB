import Foundation

extension SMBReferenceCache {
    /// What the cache knows about one file.
    struct FileEntry {
        /// Tells this entry apart from one created later at the same key, and names its bytes in the storage.
        let id: SMBCache.FileID

        /// The normalized path the file was last reported under, which the checks send to the server.
        var path: String

        /// ``CachePath/equivalenceKey(_:)`` of ``path``, under which the entry is filed for changes to equivalent
        /// paths.
        var equivalenceKey: String

        /// Ranges written through the connection since the last stat, sorted and merged. They belong to whatever
        /// version the next stat shows, so a new version keeps the bytes the storage still holds in them.
        var uploaded: [Range<FileOffset>] = []

        /// The version the blocks came from, from the last stat or listing; `nil` before the first.
        var version: FileVersion?

        /// The version of the symbolic link at the path, when the server leaves links to the client: from the last stat
        /// that showed one, or `nil` when none did since ``version`` last changed. The blocks are of the file it leads
        /// to.
        var link: FileVersion?

        /// Size the file last had: the stat's, grown by writes through the connection since. Bytes at or past it are
        /// neither stored nor handed out.
        var knownSize: FileSize?

        /// Value of ``SMBReferenceCache/tick`` at the last use, for dropping the least recently used files past
        /// ``SMBReferenceCache/entryLimit``.
        var lastUsed: UInt64

        /// Bytes the connection appended since the last stat, or `nil` when it appended none.
        var appends: Appends?

        /// Uptime of the last check against the server, or `nil` before the first.
        var lastCheck: TimeInterval?

        /// Whether a stat arrived since the last check.
        var statSinceCheck: Bool

        /// Where the next ``TrustPolicy/sampleBlocks(count:scan:)`` check picks up, as a position in the block order of
        /// the file's grid.
        var sampleCursor: FileOffset = 0

        /// Changes whenever the blocks stop matching what a check in flight looked at: dropped, rewritten, or moved.
        var contentEpoch: UInt64 = 0

        /// Whether the storage could not hold the file, so it is not cached until its version changes.
        var isTooLarge = false

        init(
            id: SMBCache.FileID,
            path: String,
            version: FileVersion?,
            knownSize: FileSize?,
            lastUsed: UInt64,
            lastCheck: TimeInterval?,
            statSinceCheck: Bool
        ) {
            self.id = id
            self.path = path
            equivalenceKey = CachePath.equivalenceKey(path)
            self.version = version
            self.knownSize = knownSize
            self.lastUsed = lastUsed
            self.lastCheck = lastCheck
            self.statSinceCheck = statSinceCheck
        }
    }

    /// Bytes the connection appended to a file since its last stat, which leave the bytes before them as they were.
    struct Appends {
        /// The size the file had before the first of them, or `nil` when unknown.
        let base: FileOffset?
        /// Bytes appended.
        var byteCount: FileSize
    }

    /// What tells a version of a file from others: which file it is, and its size, last write time, and change time.
    struct FileVersion {
        /// The server's inode value, or `0` when it reported none.
        let inode: UInt64
        let size: FileSize
        let modificationTime: SMBStat.Timestamp
        let changeTime: SMBStat.Timestamp

        init(_ stat: SMBStat) {
            inode = stat.inode
            size = stat.size
            modificationTime = stat.modificationTime
            changeTime = stat.changeTime
        }

        /// Whether both versions are known to be the same. A server that reports no inode leaves it to the size and the
        /// times.
        func isSame(as other: FileVersion?) -> Bool {
            guard let other, !isOfAnotherFile(than: other) else {
                return false
            }
            return size == other.size && modificationTime == other.modificationTime && changeTime == other.changeTime
        }

        /// Whether both versions are known to be of different files, as when another file took the path, or a link
        /// there leads elsewhere.
        func isOfAnotherFile(than other: FileVersion?) -> Bool {
            guard let other, inode != 0, other.inode != 0 else {
                return false
            }
            return inode != other.inode
        }
    }

    struct StoredStat {
        /// The stat's result, or `nil` when nothing existed at the path.
        let stat: SMBStat?
        /// ``CachePath/equivalenceKey(_:)`` of the path.
        let equivalenceKey: String
        /// Uptime when it was stored.
        let time: TimeInterval
    }

    /// What a listing says about one key.
    enum ListedEntry {
        /// The entry, the only one listed under the key.
        case entry(SMBStat)
        /// Several entries the key does not tell apart, as names that differ only in case with
        /// ``PathMatching/caseInsensitive``: the listing answers for none of them.
        case ambiguous
    }

    struct StoredListing {
        let entries: [SMBDirectory.Entry]
        /// The normalized path the directory was listed under, which the paths of ``entries`` start with.
        let path: String
        /// What the listing says about each child, by key.
        let byKey: [String: ListedEntry]
        /// The listed children, by ``CachePath/equivalenceKey(_:)``.
        let byEquivalenceKey: [String: [SMBStat]]
        /// ``CachePath/equivalenceKey(_:)`` of the directory.
        let equivalenceKey: String
        /// Uptime when it was stored.
        let time: TimeInterval
    }

    struct RunningCheck {
        let token: UInt64
        let task: Task<Void, Never>
    }
}
