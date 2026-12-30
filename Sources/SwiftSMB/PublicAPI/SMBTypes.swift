import Foundation

/// A share advertised by an SMB server.
public struct SMBShare: Equatable, Hashable, Sendable {
    /// The resource kind behind a share.
    public enum Kind: Equatable, Hashable, Sendable {
        /// A disk-backed file share.
        case diskTree

        /// A print queue share.
        case printQueue

        /// A device share.
        case device

        /// An IPC share.
        case ipc

        /// An unrecognized share kind.
        case unknown(UInt32)

        /// Creates a public share kind from a bridge value.
        init(_ bridgeValue: Bridge.ShareKind) {
            switch bridgeValue {
            case .diskTree:
                self = .diskTree
            case .printQueue:
                self = .printQueue
            case .device:
                self = .device
            case .ipc:
                self = .ipc
            case let .unknown(rawValue):
                self = .unknown(rawValue)
            }
        }
    }

    /// Attributes attached to a share.
    public struct Attributes: OptionSet, Equatable, Hashable, Sendable {
        /// The raw share attributes bitfield.
        public let rawValue: UInt32

        /// The share is temporary.
        public static let temporary = Attributes(rawValue: Bridge.ShareAttributes.temporary.rawValue)

        /// The share is hidden.
        public static let hidden = Attributes(rawValue: Bridge.ShareAttributes.hidden.rawValue)

        /// Creates share attributes from a raw bitfield.
        public init(rawValue: UInt32) {
            self.rawValue = rawValue
        }
    }

    /// The access rights a share grants, as reported by ``SMBShare/permissions``.
    ///
    /// Only servers running share-level security fill these in. Windows and Samba use user-level security and
    /// report an empty set.
    public struct Permissions: OptionSet, Equatable, Hashable, Sendable {
        /// The raw `shi2_permissions` bitfield.
        public let rawValue: UInt32

        /// Reading data and running programs.
        public static let read = Permissions(rawValue: 0x01)

        /// Writing data.
        public static let write = Permissions(rawValue: 0x02)

        /// Creating files and directories.
        public static let create = Permissions(rawValue: 0x04)

        /// Executing programs.
        public static let execute = Permissions(rawValue: 0x08)

        /// Deleting files and directories.
        public static let delete = Permissions(rawValue: 0x10)

        /// Changing attributes.
        public static let attributes = Permissions(rawValue: 0x20)

        /// Changing permissions.
        public static let changePermissions = Permissions(rawValue: 0x40)

        /// Every access right.
        public static let all: Permissions = [
            .read,
            .write,
            .create,
            .execute,
            .delete,
            .attributes,
            .changePermissions,
        ]

        /// Creates share permissions from a raw bitfield.
        public init(rawValue: UInt32) {
            self.rawValue = rawValue
        }
    }

    /// How much information to request about each share.
    public enum Detail: Equatable, Hashable, Sendable {
        /// The name, kind, attributes and remark of each share.
        case standard

        /// Everything ``standard`` returns, plus ``SMBShare/path``, ``SMBShare/permissions``,
        /// ``SMBShare/maximumUsers`` and ``SMBShare/currentUsers``.
        ///
        /// Windows servers return this level only to administrators and operators, and fail the request with
        /// ``SMBStatus/accessDenied`` for any other user. Samba returns it to every user.
        case full

        /// The bridge enumeration level that returns this detail.
        var bridgeValue: Bridge.ShareEnumerationLevel {
            switch self {
            case .standard: .detailed
            case .full: .full
            }
        }
    }

    /// The share name.
    public let name: String

    /// The share kind, when detailed enumeration returned one.
    public let kind: Kind?

    /// The share attributes.
    public let attributes: Attributes

    /// A server-provided share description.
    public let remark: String?

    /// The share's path on the server, such as `C:\Data`.
    ///
    /// `nil` unless the share was listed with ``Detail/full``.
    public let path: String?

    /// The access rights the share grants.
    ///
    /// `nil` unless the share was listed with ``Detail/full``. Servers running user-level security, such as
    /// Windows and Samba, report an empty set.
    public let permissions: Permissions?

    /// The number of users that can use the share at once.
    ///
    /// `nil` when the share has no limit, and unless the share was listed with ``Detail/full``.
    public let maximumUsers: UInt32?

    /// The number of users currently using the share.
    ///
    /// `nil` unless the share was listed with ``Detail/full``.
    public let currentUsers: UInt32?

    /// A Boolean value indicating whether the share is hidden.
    public var isHidden: Bool {
        attributes.contains(.hidden)
    }

    /// A Boolean value indicating whether the share is temporary.
    public var isTemporary: Bool {
        attributes.contains(.temporary)
    }

    /// Creates a share value.
    ///
    /// - Parameters:
    ///   - name: The share name.
    ///   - kind: The share kind.
    ///   - attributes: Share attributes.
    ///   - remark: A server-provided share description.
    ///   - path: The share's path on the server.
    ///   - permissions: The access rights the share grants.
    ///   - maximumUsers: The number of users that can use the share at once, or `nil` for no limit.
    ///   - currentUsers: The number of users currently using the share.
    public init(
        name: String,
        kind: Kind?,
        attributes: Attributes = [],
        remark: String? = nil,
        path: String? = nil,
        permissions: Permissions? = nil,
        maximumUsers: UInt32? = nil,
        currentUsers: UInt32? = nil
    ) {
        self.name = name
        self.kind = kind
        self.attributes = attributes
        self.remark = remark
        self.path = path
        self.permissions = permissions
        self.maximumUsers = maximumUsers
        self.currentUsers = currentUsers
    }

    /// Creates a public share value from a bridge value.
    init(_ bridgeValue: Bridge.Share) {
        name = bridgeValue.name
        kind = bridgeValue.kind.map(Kind.init)
        attributes = Attributes(rawValue: bridgeValue.attributes.rawValue)
        remark = bridgeValue.remark
        path = bridgeValue.path
        permissions = bridgeValue.permissions.map { Permissions(rawValue: $0) }
        maximumUsers = bridgeValue.maximumUsers
        currentUsers = bridgeValue.currentUsers
    }
}

/// Metadata for a file, directory, or link.
public struct SMBStat: Equatable, Hashable, Sendable {
    /// The node type.
    public let type: NodeType

    /// The number of hard links, or `0` when it is not known.
    ///
    /// Servers don't report it for the entries of a directory, so it is `0` there, and in a stat that a cache answers
    /// from a listing.
    public let linkCount: UInt32

    /// The server-provided inode value.
    public let inode: UInt64

    /// The node size, in bytes.
    public let size: FileSize

    /// The time the file was created.
    public let creationTime: Timestamp

    /// The time the file's contents were last modified.
    public let modificationTime: Timestamp

    /// The time the file's metadata was last changed.
    public let changeTime: Timestamp

    /// The time the file was last accessed.
    public let accessTime: Timestamp

    /// The Windows file attributes reported by the server.
    public let attributes: Attributes

    /// The reparse tag (`IO_REPARSE_TAG_*`, see MS-FSCC 2.1.2.1) of the item, or `nil` if it is not a reparse point
    /// or the server did not report one.
    public let reparseTag: UInt32?

    /// Creates metadata from `SMBStat.Timestamp` values, for a cache, or for a client or a file of your own.
    ///
    /// - Parameters:
    ///   - type: The node type.
    ///   - size: The node size, in bytes.
    ///   - attributes: The Windows file attributes.
    ///   - modificationTime: When the contents last changed.
    ///   - changeTime: When the metadata last changed, or `nil` for `modificationTime`.
    ///   - accessTime: When the file was last accessed, or `nil` for `modificationTime`.
    ///   - creationTime: When the file was created, or `nil` for `modificationTime`.
    ///   - inode: The server's inode value.
    ///   - linkCount: The number of hard links.
    ///   - reparseTag: The reparse tag, or `nil` if the item is not a reparse point.
    public init(
        type: NodeType,
        size: FileSize,
        attributes: Attributes = [],
        modificationTime: Timestamp,
        changeTime: Timestamp? = nil,
        accessTime: Timestamp? = nil,
        creationTime: Timestamp? = nil,
        inode: UInt64 = 0,
        linkCount: UInt32 = 1,
        reparseTag: UInt32? = nil
    ) {
        self.type = type
        self.size = size
        self.attributes = attributes
        self.inode = inode
        self.linkCount = linkCount
        self.reparseTag = reparseTag
        self.modificationTime = modificationTime
        self.changeTime = changeTime ?? modificationTime
        self.accessTime = accessTime ?? modificationTime
        self.creationTime = creationTime ?? modificationTime
    }

    /// Creates metadata from `Date` values, for a cache, or for a client or a file of your own.
    ///
    /// - Parameters:
    ///   - type: The node type.
    ///   - size: The node size, in bytes.
    ///   - attributes: The Windows file attributes.
    ///   - modificationTime: When the contents last changed.
    ///   - changeTime: When the metadata last changed, or `nil` for `modificationTime`.
    ///   - accessTime: When the file was last accessed, or `nil` for `modificationTime`.
    ///   - creationTime: When the file was created, or `nil` for `modificationTime`.
    ///   - inode: The server's inode value.
    ///   - linkCount: The number of hard links.
    ///   - reparseTag: The reparse tag, or `nil` if the item is not a reparse point.
    public init(
        type: NodeType,
        size: FileSize,
        attributes: Attributes = [],
        modificationTime: Date,
        changeTime: Date? = nil,
        accessTime: Date? = nil,
        creationTime: Date? = nil,
        inode: UInt64 = 0,
        linkCount: UInt32 = 1,
        reparseTag: UInt32? = nil
    ) {
        let modified = Timestamp(modificationTime)
        self.init(
            type: type,
            size: size,
            attributes: attributes,
            modificationTime: modified,
            changeTime: changeTime.map(Timestamp.init) ?? modified,
            accessTime: accessTime.map(Timestamp.init) ?? modified,
            creationTime: creationTime.map(Timestamp.init) ?? modified,
            inode: inode,
            linkCount: linkCount,
            reparseTag: reparseTag
        )
    }

    /// Creates a public stat value from a bridge value.
    init(_ bridgeValue: Bridge.Stat) {
        type = NodeType(bridgeValue.type)
        linkCount = bridgeValue.linkCount
        inode = bridgeValue.inode
        size = bridgeValue.size
        accessTime = Timestamp(bridgeValue.accessTime)
        modificationTime = Timestamp(bridgeValue.modificationTime)
        changeTime = Timestamp(bridgeValue.changeTime)
        creationTime = Timestamp(bridgeValue.creationTime)
        attributes = Attributes(rawValue: bridgeValue.attributes.rawValue)
        let isReparsePoint = attributes.contains(.reparsePoint)
        reparseTag = isReparsePoint && bridgeValue.reparseTag != 0 ? bridgeValue.reparseTag : nil
    }
}

public extension SMBStat {
    /// The kind of filesystem node represented by a path or directory entry.
    enum NodeType: Equatable, Hashable, Sendable {
        /// A regular file.
        case file

        /// A directory.
        case directory

        /// A symbolic link.
        case link

        /// A named pipe (FIFO).
        ///
        /// Only reported for the reparse points WSL uses to store non-regular files on a Windows filesystem.
        case fifo

        /// A character device.
        ///
        /// Only reported for the reparse points WSL uses to store non-regular files on a Windows filesystem.
        case characterDevice

        /// A block device.
        ///
        /// Only reported for the reparse points WSL uses to store non-regular files on a Windows filesystem.
        case blockDevice

        /// A Unix domain socket.
        ///
        /// Only reported for the reparse points WSL uses to store non-regular files on a Windows filesystem.
        case socket

        /// An unrecognized node type.
        case unknown(UInt32)

        /// Creates a public node type from a bridge value.
        init(_ bridgeValue: Bridge.NodeType) {
            switch bridgeValue {
            case .file:
                self = .file
            case .directory:
                self = .directory
            case .link:
                self = .link
            case .fifo:
                self = .fifo
            case .characterDevice:
                self = .characterDevice
            case .blockDevice:
                self = .blockDevice
            case .socket:
                self = .socket
            }
        }
    }

    /// A high-precision file timestamp reported by an SMB server.
    ///
    /// Servers keep dates in units of 100 nanoseconds, and a timestamp has every digit of them, so that two versions of
    /// a file can be told apart. ``date`` converts to Foundation's `Date`, which for a current date counts in steps of
    /// more than that.
    struct Timestamp: Equatable, Hashable, Comparable, Sendable {
        /// Whole seconds since the Unix epoch (negative before 1970-01-01).
        public let seconds: Int64

        /// Nanoseconds component after ``seconds``.
        public let nanoseconds: UInt64

        /// The timestamp represented as a `Date`.
        public var date: Date {
            Date(seconds: seconds, nanoseconds: nanoseconds)
        }

        /// Creates a timestamp from whole seconds and nanoseconds since the Unix epoch.
        public init(seconds: Int64, nanoseconds: UInt64 = 0) {
            self.seconds = seconds
            self.nanoseconds = nanoseconds
        }

        /// Creates a timestamp from a `Date`.
        public init(_ date: Date) {
            (seconds, nanoseconds) = date.secondsAndNanoseconds
        }

        /// Creates a timestamp from the time a server keeps.
        init(_ bridgeValue: Bridge.FileTime) {
            self.init(seconds: bridgeValue.seconds, nanoseconds: bridgeValue.nanoseconds)
        }

        public static func < (lhs: Timestamp, rhs: Timestamp) -> Bool {
            (lhs.seconds, lhs.nanoseconds) < (rhs.seconds, rhs.nanoseconds)
        }
    }

    /// File attributes reported by an SMB server.
    struct Attributes: OptionSet, Equatable, Hashable, Sendable {
        /// The raw attribute bitfield.
        public let rawValue: UInt32

        /// The file is read-only.
        public static let readOnly = Attributes(rawValue: 0x0000_0001)

        /// The file is hidden.
        public static let hidden = Attributes(rawValue: 0x0000_0002)

        /// The file is a system file.
        public static let system = Attributes(rawValue: 0x0000_0004)

        /// The item is a directory.
        public static let directory = Attributes(rawValue: 0x0000_0010)

        /// The file should be archived.
        public static let archive = Attributes(rawValue: 0x0000_0020)

        /// The file has no other attributes set.
        public static let normal = Attributes(rawValue: 0x0000_0080)

        /// The file is being used for temporary storage.
        public static let temporary = Attributes(rawValue: 0x0000_0100)

        /// The file is a sparse file.
        public static let sparseFile = Attributes(rawValue: 0x0000_0200)

        /// The file has an associated reparse point.
        public static let reparsePoint = Attributes(rawValue: 0x0000_0400)

        /// The file is compressed.
        public static let compressed = Attributes(rawValue: 0x0000_0800)

        /// The file is offline.
        public static let offline = Attributes(rawValue: 0x0000_1000)

        /// The file will not be indexed by the content indexing service.
        public static let notContentIndexed = Attributes(rawValue: 0x0000_2000)

        /// The file is encrypted.
        public static let encrypted = Attributes(rawValue: 0x0000_4000)

        /// Creates file attributes from a raw bitfield.
        public init(rawValue: UInt32) {
            self.rawValue = rawValue
        }
    }
}

/// Filesystem statistics for a share path.
public struct SMBFilesystemStat: Equatable, Hashable, Sendable {
    /// What a filesystem supports, as reported by ``SMBFilesystemStat/flags``.
    ///
    /// Bits without a name here are kept in ``rawValue`` (`FileSystemAttributes`, see MS-FSCC 2.5.1).
    public struct Flags: OptionSet, Equatable, Hashable, Sendable {
        /// The raw `FileSystemAttributes` bitfield.
        public let rawValue: UInt32

        /// Names that differ only in case can be told apart.
        public static let caseSensitiveSearch = Flags(rawValue: 0x0000_0001)

        /// Names keep the case they were given.
        public static let casePreservedNames = Flags(rawValue: 0x0000_0002)

        /// Names are stored as Unicode.
        public static let unicodeOnDisk = Flags(rawValue: 0x0000_0004)

        /// Access-control lists are kept and enforced.
        public static let persistentACLs = Flags(rawValue: 0x0000_0008)

        /// Files can be compressed one by one.
        public static let fileCompression = Flags(rawValue: 0x0000_0010)

        /// Users can have disk quotas.
        public static let volumeQuotas = Flags(rawValue: 0x0000_0020)

        /// Files can be sparse.
        public static let sparseFiles = Flags(rawValue: 0x0000_0040)

        /// Items can be reparse points, such as symbolic links.
        public static let reparsePoints = Flags(rawValue: 0x0000_0080)

        /// The whole volume is compressed.
        public static let compressedVolume = Flags(rawValue: 0x0000_8000)

        /// Items can have object identifiers.
        public static let objectIDs = Flags(rawValue: 0x0001_0000)

        /// Files can be encrypted by the filesystem.
        public static let encryption = Flags(rawValue: 0x0002_0000)

        /// Files can have named streams.
        public static let namedStreams = Flags(rawValue: 0x0004_0000)

        /// The volume is read-only.
        public static let readOnlyVolume = Flags(rawValue: 0x0008_0000)

        /// Files can have hard links.
        public static let hardLinks = Flags(rawValue: 0x0040_0000)

        /// Items can have extended attributes.
        public static let extendedAttributes = Flags(rawValue: 0x0080_0000)

        /// Files can share blocks, so a copy of a range need not take space.
        public static let blockCloning = Flags(rawValue: 0x0800_0000)

        /// Creates filesystem flags from a raw bitfield.
        public init(rawValue: UInt32) {
            self.rawValue = rawValue
        }
    }

    /// The preferred block size for filesystem operations.
    public let blockSize: FileSize

    /// The fundamental filesystem fragment size, which over SMB is always ``blockSize``.
    public let fragmentSize: FileSize

    /// The total number of blocks.
    public let blocks: UInt64

    /// The number of free blocks on the volume, whoever may use them.
    public let freeBlocks: UInt64

    /// The number of blocks available to the current user, which a quota can make lower than ``freeBlocks``.
    public let availableBlocks: UInt64

    /// The serial number of the volume, or `0` when the server does not report one.
    public let filesystemID: UInt32

    /// What the filesystem supports, as the server reports it. Empty when it does not.
    public let flags: Flags

    /// The longest name a file can have, in UTF-16 code units, or `0` when the server does not report it.
    public let maximumNameLength: UInt32

    /// The label of the volume, or `nil` when it has none or the server does not report it.
    ///
    /// Samba reports the share name unless its `volume` option sets another one.
    public let volumeName: String?

    /// The name of the filesystem, such as `NTFS` or `ReFS`, or `nil` when the server does not report it.
    ///
    /// It does not prove which filesystem holds the share: Samba reports `NTFS` whatever the filesystem is, unless its
    /// `fstype` option sets another name.
    public let filesystemName: String?

    /// The total capacity of the filesystem, in bytes.
    ///
    /// Saturates at `FileSize.max` if the server reports values whose product does not fit.
    public var totalBytes: FileSize {
        Self.byteCount(blocks: blocks, blockSize: blockSize)
    }

    /// The number of free bytes on the filesystem.
    ///
    /// Saturates at `FileSize.max` if the server reports values whose product does not fit.
    public var freeBytes: FileSize {
        Self.byteCount(blocks: freeBlocks, blockSize: blockSize)
    }

    /// The number of bytes available to the current user.
    ///
    /// Saturates at `FileSize.max` if the server reports values whose product does not fit.
    public var availableBytes: FileSize {
        Self.byteCount(blocks: availableBlocks, blockSize: blockSize)
    }

    /// Multiplies server-reported values without trapping on overflow.
    private static func byteCount(blocks: UInt64, blockSize: FileSize) -> FileSize {
        let (bytes, overflow) = blocks.multipliedReportingOverflow(by: blockSize)
        return overflow ? .max : bytes
    }

    /// Creates file system statistics, for a client of your own.
    ///
    /// - Parameters:
    ///   - blockSize: The block size, in bytes.
    ///   - blocks: The number of blocks.
    ///   - freeBlocks: The number of free blocks.
    ///   - availableBlocks: The number of blocks available to the current user, or `nil` for `freeBlocks`.
    ///   - maximumNameLength: The maximum file name length, or `0` when it is not known.
    ///   - filesystemID: The serial number of the volume, or `0` when it is not known.
    ///   - flags: What the filesystem supports.
    ///   - volumeName: The label of the volume, or `nil` when it has none.
    ///   - filesystemName: The name of the filesystem, or `nil` when it is not known.
    public init(
        blockSize: FileSize,
        blocks: UInt64,
        freeBlocks: UInt64,
        availableBlocks: UInt64? = nil,
        maximumNameLength: UInt32 = 255,
        filesystemID: UInt32 = 0,
        flags: Flags = [],
        volumeName: String? = nil,
        filesystemName: String? = nil
    ) {
        self.blockSize = blockSize
        fragmentSize = blockSize
        self.blocks = blocks
        self.freeBlocks = freeBlocks
        self.availableBlocks = availableBlocks ?? freeBlocks
        self.filesystemID = filesystemID
        self.flags = flags
        self.maximumNameLength = maximumNameLength
        self.volumeName = volumeName
        self.filesystemName = filesystemName
    }

    /// Creates a public filesystem stat value from a bridge value.
    init(_ bridgeValue: Bridge.VFSStat) {
        self.init(
            blockSize: bridgeValue.blockSize,
            blocks: bridgeValue.blocks,
            freeBlocks: bridgeValue.freeBlocks,
            availableBlocks: bridgeValue.availableBlocks,
            maximumNameLength: bridgeValue.maximumNameLength,
            filesystemID: bridgeValue.filesystemID,
            flags: Flags(rawValue: bridgeValue.flags.rawValue),
            volumeName: bridgeValue.volumeName,
            filesystemName: bridgeValue.filesystemName
        )
    }
}

public extension SMBDirectory {
    /// An entry returned while reading or listing an SMB directory.
    struct Entry: Equatable, Hashable, Sendable {
        /// The entry name within its directory.
        public let name: String

        /// The share-relative path of the entry.
        public let path: String

        /// Metadata for the entry.
        public let stat: SMBStat

        /// Creates a directory entry, for a cache, or for a client of your own.
        ///
        /// - Parameters:
        ///   - name: The entry name.
        ///   - path: The share-relative path, or `nil` to use `name`.
        ///   - stat: Metadata for the entry.
        public init(name: String, path: String? = nil, stat: SMBStat) {
            self.name = name
            self.path = path ?? name
            self.stat = stat
        }

        /// Creates a public directory entry from a bridge value and its directory path.
        init(_ bridgeValue: Bridge.DirectoryEntry, inDirectory directoryPath: String) {
            self.init(name: bridgeValue.name, inDirectory: directoryPath, stat: SMBStat(bridgeValue.stat))
        }

        /// Creates the entry named `name` of the directory at `directoryPath`.
        init(name: String, inDirectory directoryPath: String, stat: SMBStat) {
            let standsAlone = directoryPath.isEmpty || name == "." || name == ".."
            self.init(name: name, path: standsAlone ? name : "\(directoryPath)/\(name)", stat: stat)
        }
    }
}

/// Components parsed from an SMB URL, such as `smb://DOMAIN;user@server:445/share/path`.
///
/// The host, the domain, the user, the share and the path are given without the percent escapes of the URL:
/// `My%20Files` is `My Files`. A `%` that starts no escape, because no two hexadecimal digits follow it, stays as it
/// is.
///
/// The zone of an IPv6 address can follow an escaped `%`, as in `smb://[fe80::1%25en0]/share`, or a plain one.
public struct SMBURL: Equatable, Hashable, Sendable {
    /// The server location, carrying host, optional port, and optional domain.
    public let location: SMBLocation

    /// The user component, if present. A password after it in the URL is left out.
    public let user: String?

    /// The share component.
    public let share: String

    /// The path component, relative to the share root.
    public let path: String?

    /// Parses an SMB URL string into its components.
    ///
    /// - Parameter string: An SMB URL, such as `smb://server/share/path`.
    /// - Throws: ``SMBError`` if `string` is not a valid SMB URL, also when its percent escapes don't give valid UTF-8,
    /// or its host and port are not ones that ``SMBLocation/init(_:)`` accepts.
    public init(_ string: String) throws {
        try SMBPathValidation.validateCString(string, operation: "SMBURL.init")
        let bridgeValue = try Bridge.parseURL(string)
        func decoded(_ component: String) throws -> String {
            guard let decoded = component.percentDecoded else {
                throw SMBError.invalidArgument(.invalidPercentEncoding(component), operation: "SMBURL.init")
            }
            try SMBPathValidation.validateCString(decoded, operation: "SMBURL.init")
            return decoded
        }
        share = try decoded(bridgeValue.share)
        path = try bridgeValue.path.map(decoded)
        // The colon is looked for before an escaped one becomes like it.
        user = try bridgeValue.user.map { user in
            try decoded(String(Substring(user.utf8.prefix { $0 != UInt8(ascii: ":") })))
        }
        try SMBPathValidation.validateShareName(share, operation: "SMBURL.init")
        if let path {
            try SMBPathValidation.validatePath(path, operation: "SMBURL.init", allowRoot: true, validation: .smb)
        }
        var parsedLocation = try SMBLocation(urlServer: bridgeValue.server, operation: "SMBURL.init")
        parsedLocation.domain = try bridgeValue.domain.map(decoded)
        location = parsedLocation
    }
}
