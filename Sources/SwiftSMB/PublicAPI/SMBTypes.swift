import Foundation

/// A share advertised by an SMB server.
public struct SMBShare: Equatable, Hashable, CustomDebugStringConvertible, Sendable {
    /// The resource kind behind a share.
    public enum Kind: Equatable, Hashable, CustomDebugStringConvertible, Sendable {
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

        public var debugDescription: String {
            switch self {
            case .diskTree: "SMBShare.Kind.diskTree"
            case .printQueue: "SMBShare.Kind.printQueue"
            case .device: "SMBShare.Kind.device"
            case .ipc: "SMBShare.Kind.ipc"
            case let .unknown(rawValue): "SMBShare.Kind.unknown(\(hex(rawValue)))"
            }
        }
    }

    /// Attributes attached to a share.
    public struct Attributes: OptionSet, Equatable, Hashable, CustomDebugStringConvertible, Sendable {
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

        public var debugDescription: String {
            describeFlags([
                (.temporary, "temporary"),
                (.hidden, "hidden"),
            ], typeName: "SMBShare.Attributes")
        }
    }

    /// The access rights a share grants, as reported by ``SMBShare/permissions``.
    ///
    /// Only servers running share-level security fill these in. Windows and Samba use user-level security and
    /// report an empty set.
    public struct Permissions: OptionSet, Equatable, Hashable, CustomDebugStringConvertible, Sendable {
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

        public var debugDescription: String {
            describeFlags([
                (.read, "read"),
                (.write, "write"),
                (.create, "create"),
                (.execute, "execute"),
                (.delete, "delete"),
                (.attributes, "attributes"),
                (.changePermissions, "changePermissions"),
            ], typeName: "SMBShare.Permissions")
        }
    }

    /// How much information to request about each share.
    public enum Detail: Equatable, Hashable, CustomDebugStringConvertible, Sendable {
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

        public var debugDescription: String {
            switch self {
            case .standard: "SMBShare.Detail.standard"
            case .full: "SMBShare.Detail.full"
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

    public var debugDescription: String {
        var description = "SMBShare(name: \(name), kind: \(String(describing: kind)), "
            + "attributes: \(attributes.debugDescription), remark: \(String(describing: remark))"
        if let path {
            description += ", path: \(path)"
        }
        if let permissions {
            description += ", permissions: \(permissions.debugDescription)"
        }
        if let maximumUsers {
            description += ", maximumUsers: \(maximumUsers)"
        }
        if let currentUsers {
            description += ", currentUsers: \(currentUsers)"
        }
        return description + ")"
    }
}

/// The kind of filesystem node represented by a path or directory entry.
public enum SMBNodeType: Equatable, CustomDebugStringConvertible, Sendable {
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
        case let .unknown(rawValue):
            self = .unknown(rawValue)
        }
    }

    public var debugDescription: String {
        switch self {
        case .file: "SMBNodeType.file"
        case .directory: "SMBNodeType.directory"
        case .link: "SMBNodeType.link"
        case .fifo: "SMBNodeType.fifo"
        case .characterDevice: "SMBNodeType.characterDevice"
        case .blockDevice: "SMBNodeType.blockDevice"
        case .socket: "SMBNodeType.socket"
        case let .unknown(rawValue): "SMBNodeType.unknown(\(hex(rawValue)))"
        }
    }
}

/// A negotiated SMB protocol dialect, as reported by the server after connecting.
public enum SMBNegotiatedDialect: Equatable, CustomDebugStringConvertible, Sendable {
    /// SMB 2.0.2.
    case smb2_02

    /// SMB 2.1.
    case smb2_10

    /// SMB 3.0.
    case smb3_00

    /// SMB 3.0.2.
    case smb3_02

    /// SMB 3.1.1.
    case smb3_11

    /// An unrecognized dialect revision.
    case unknown(UInt16)

    /// Creates a negotiated dialect from the raw dialect revision reported by the server.
    public init(rawValue: UInt16) {
        switch rawValue {
        case 0x0202:
            self = .smb2_02
        case 0x0210:
            self = .smb2_10
        case 0x0300:
            self = .smb3_00
        case 0x0302:
            self = .smb3_02
        case 0x0311:
            self = .smb3_11
        default:
            self = .unknown(rawValue)
        }
    }

    /// The raw dialect revision, as the server reports it.
    public var rawValue: UInt16 {
        switch self {
        case .smb2_02: 0x0202
        case .smb2_10: 0x0210
        case .smb3_00: 0x0300
        case .smb3_02: 0x0302
        case .smb3_11: 0x0311
        case let .unknown(rawValue): rawValue
        }
    }

    public var debugDescription: String {
        switch self {
        case .smb2_02: "SMBNegotiatedDialect.smb2_02"
        case .smb2_10: "SMBNegotiatedDialect.smb2_10"
        case .smb3_00: "SMBNegotiatedDialect.smb3_00"
        case .smb3_02: "SMBNegotiatedDialect.smb3_02"
        case .smb3_11: "SMBNegotiatedDialect.smb3_11"
        case let .unknown(rawValue): "SMBNegotiatedDialect.unknown(\(hex(rawValue)))"
        }
    }
}

/// The presence and kind of an item at a share-relative path.
public enum SMBItemExistence: Equatable, CustomDebugStringConvertible, Sendable {
    /// No item exists at the path.
    case `false`

    /// A regular file exists at the path.
    case file

    /// A directory exists at the path.
    case directory

    /// A symbolic link exists at the path.
    case link

    /// Another kind of item exists at the path.
    case other

    /// Creates an item existence value from a node type.
    init(_ nodeType: SMBNodeType) {
        switch nodeType {
        case .file:
            self = .file
        case .directory:
            self = .directory
        case .link:
            self = .link
        case .fifo, .characterDevice, .blockDevice, .socket, .unknown:
            self = .other
        }
    }

    public var debugDescription: String {
        switch self {
        case .false: "SMBItemExistence.false"
        case .file: "SMBItemExistence.file"
        case .directory: "SMBItemExistence.directory"
        case .link: "SMBItemExistence.link"
        case .other: "SMBItemExistence.other"
        }
    }
}

/// Metadata for a file, directory, or link.
///
/// Timestamps before 1970-01-01, including the zero timestamp some servers report for an unknown time, are not
/// represented correctly: `libsmb2` converts them with unsigned arithmetic, so they read back as dates far in the
/// future.
public struct SMBStat: Equatable, CustomDebugStringConvertible, Sendable {
    /// The node type.
    public let type: SMBNodeType

    /// The number of hard links.
    public let linkCount: UInt32

    /// The server-provided inode value.
    public let inode: UInt64

    /// The node size, in bytes.
    public let size: FileSize

    /// The access time, in seconds since the Unix epoch (negative before 1970).
    public let accessTimeSeconds: Int64

    /// Nanoseconds component for ``accessTime``.
    public let accessTimeNanoseconds: UInt64

    /// The modification time, in seconds since the Unix epoch (negative before 1970).
    public let modificationTimeSeconds: Int64

    /// Nanoseconds component for ``modificationTime``.
    public let modificationTimeNanoseconds: UInt64

    /// The metadata change time, in seconds since the Unix epoch (negative before 1970).
    public let changeTimeSeconds: Int64

    /// Nanoseconds component for ``changeTime``.
    public let changeTimeNanoseconds: UInt64

    /// The creation time, in seconds since the Unix epoch (negative before 1970).
    public let birthTimeSeconds: Int64

    /// Nanoseconds component for ``birthTime``.
    public let birthTimeNanoseconds: UInt64

    /// The Windows file attributes reported by the server.
    public let attributes: SMBFileAttributes

    /// The reparse tag (`IO_REPARSE_TAG_*`, see MS-FSCC 2.1.2.1) of the item, or `nil` if it is not a reparse point
    /// or the server did not report one.
    public let reparseTag: UInt32?
    
    /// The time the file was last accessed.
    public var accessTime: Date {
        Date(seconds: accessTimeSeconds, nanoseconds: accessTimeNanoseconds)
    }

    /// The time the file was last modified.
    public var modificationTime: Date {
        Date(seconds: modificationTimeSeconds, nanoseconds: modificationTimeNanoseconds)
    }

    /// The time the file's metadata was last changed.
    public var changeTime: Date {
        Date(seconds: changeTimeSeconds, nanoseconds: changeTimeNanoseconds)
    }

    /// The time the file was created.
    public var birthTime: Date {
        Date(seconds: birthTimeSeconds, nanoseconds: birthTimeNanoseconds)
    }

    /// Creates metadata, for a cache, or for a client or a file of your own.
    ///
    /// - Parameters:
    ///   - type: The node type.
    ///   - size: The node size, in bytes.
    ///   - attributes: The Windows file attributes.
    ///   - modificationTime: When the contents last changed.
    ///   - changeTime: When the metadata last changed, or `nil` for `modificationTime`.
    ///   - accessTime: When the file was last accessed, or `nil` for `modificationTime`.
    ///   - birthTime: When the file was created, or `nil` for `modificationTime`.
    ///   - inode: The server's inode value.
    ///   - linkCount: The number of hard links.
    ///   - reparseTag: The reparse tag, or `nil` if the item is not a reparse point.
    public init(
        type: SMBNodeType,
        size: FileSize,
        attributes: SMBFileAttributes = [],
        modificationTime: Date,
        changeTime: Date? = nil,
        accessTime: Date? = nil,
        birthTime: Date? = nil,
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
        (modificationTimeSeconds, modificationTimeNanoseconds) = modificationTime.secondsAndNanoseconds
        (changeTimeSeconds, changeTimeNanoseconds) = (changeTime ?? modificationTime).secondsAndNanoseconds
        (accessTimeSeconds, accessTimeNanoseconds) = (accessTime ?? modificationTime).secondsAndNanoseconds
        (birthTimeSeconds, birthTimeNanoseconds) = (birthTime ?? modificationTime).secondsAndNanoseconds
    }

    /// Creates a public stat value from a bridge value.
    init(_ bridgeValue: Bridge.Stat) {
        type = SMBNodeType(bridgeValue.type)
        linkCount = bridgeValue.linkCount
        inode = bridgeValue.inode
        size = bridgeValue.size
        accessTimeSeconds = bridgeValue.accessTime
        accessTimeNanoseconds = bridgeValue.accessTimeNanoseconds
        modificationTimeSeconds = bridgeValue.modificationTime
        modificationTimeNanoseconds = bridgeValue.modificationTimeNanoseconds
        changeTimeSeconds = bridgeValue.changeTime
        changeTimeNanoseconds = bridgeValue.changeTimeNanoseconds
        birthTimeSeconds = bridgeValue.birthTime
        birthTimeNanoseconds = bridgeValue.birthTimeNanoseconds
        attributes = SMBFileAttributes(rawValue: bridgeValue.attributes.rawValue)
        let isReparsePoint = attributes.contains(.reparsePoint)
        reparseTag = isReparsePoint && bridgeValue.reparseTag != 0 ? bridgeValue.reparseTag : nil
    }

    public var debugDescription: String {
        "SMBStat(type: \(type.debugDescription), size: \(size), inode: \(inode), linkCount: \(linkCount))"
    }
}

/// Filesystem statistics for a share path.
public struct SMBFilesystemStat: Equatable, CustomDebugStringConvertible, Sendable {
    /// The preferred block size for filesystem operations.
    public let blockSize: FileSize

    /// The fundamental filesystem fragment size.
    public let fragmentSize: FileSize

    /// The total number of blocks.
    public let blocks: UInt64

    /// The number of free blocks.
    public let freeBlocks: UInt64

    /// The number of blocks available to the current user.
    public let availableBlocks: UInt64

    /// The total file node count.
    public let fileCount: UInt32

    /// The number of free file nodes.
    public let freeFileCount: UInt32

    /// The number of file nodes available to the current user.
    public let availableFileCount: UInt32

    /// The filesystem identifier.
    public let filesystemID: UInt32

    /// Filesystem flags returned by the server.
    public let flags: UInt32

    /// The maximum supported file name length.
    public let maximumNameLength: UInt32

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
    ///   - maximumNameLength: The maximum file name length.
    public init(
        blockSize: FileSize,
        blocks: UInt64,
        freeBlocks: UInt64,
        availableBlocks: UInt64? = nil,
        maximumNameLength: UInt32 = 255
    ) {
        self.blockSize = blockSize
        fragmentSize = blockSize
        self.blocks = blocks
        self.freeBlocks = freeBlocks
        self.availableBlocks = availableBlocks ?? freeBlocks
        fileCount = 0
        freeFileCount = 0
        availableFileCount = 0
        filesystemID = 0
        flags = 0
        self.maximumNameLength = maximumNameLength
    }

    /// Creates a public filesystem stat value from a bridge value.
    init(_ bridgeValue: Bridge.VFSStat) {
        blockSize = FileSize(bridgeValue.blockSize)
        fragmentSize = FileSize(bridgeValue.fragmentSize)
        blocks = bridgeValue.blocks
        freeBlocks = bridgeValue.freeBlocks
        availableBlocks = bridgeValue.availableBlocks
        fileCount = bridgeValue.fileCount
        freeFileCount = bridgeValue.freeFileCount
        availableFileCount = bridgeValue.availableFileCount
        filesystemID = bridgeValue.filesystemID
        flags = bridgeValue.flags
        maximumNameLength = bridgeValue.maximumNameLength
    }

    public var debugDescription: String {
        "SMBFilesystemStat(blockSize: \(blockSize), fragmentSize: \(fragmentSize), blocks: \(blocks), freeBlocks: \(freeBlocks), availableBlocks: \(availableBlocks), freeBytes: \(freeBytes), availableBytes: \(availableBytes), fileCount: \(fileCount), freeFileCount: \(freeFileCount), availableFileCount: \(availableFileCount), filesystemID: \(filesystemID), flags: \(flags), maximumNameLength: \(maximumNameLength))"
    }
}

/// File attributes reported by an SMB server.
public struct SMBFileAttributes: OptionSet, Equatable, Hashable, CustomDebugStringConvertible, Sendable {
    /// The raw attribute bitfield.
    public let rawValue: UInt32

    /// The file is read-only.
    public static let readOnly = SMBFileAttributes(rawValue: 0x0000_0001)

    /// The file is hidden.
    public static let hidden = SMBFileAttributes(rawValue: 0x0000_0002)

    /// The file is a system file.
    public static let system = SMBFileAttributes(rawValue: 0x0000_0004)

    /// The item is a directory.
    public static let directory = SMBFileAttributes(rawValue: 0x0000_0010)

    /// The file should be archived.
    public static let archive = SMBFileAttributes(rawValue: 0x0000_0020)

    /// The file has no other attributes set.
    public static let normal = SMBFileAttributes(rawValue: 0x0000_0080)

    /// The file is being used for temporary storage.
    public static let temporary = SMBFileAttributes(rawValue: 0x0000_0100)

    /// The file is a sparse file.
    public static let sparseFile = SMBFileAttributes(rawValue: 0x0000_0200)

    /// The file has an associated reparse point.
    public static let reparsePoint = SMBFileAttributes(rawValue: 0x0000_0400)

    /// The file is compressed.
    public static let compressed = SMBFileAttributes(rawValue: 0x0000_0800)

    /// The file is offline.
    public static let offline = SMBFileAttributes(rawValue: 0x0000_1000)

    /// The file will not be indexed by the content indexing service.
    public static let notContentIndexed = SMBFileAttributes(rawValue: 0x0000_2000)

    /// The file is encrypted.
    public static let encrypted = SMBFileAttributes(rawValue: 0x0000_4000)

    /// Creates file attributes from a raw bitfield.
    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public var debugDescription: String {
        describeFlags([
            (.readOnly, "readOnly"),
            (.hidden, "hidden"),
            (.system, "system"),
            (.directory, "directory"),
            (.archive, "archive"),
            (.normal, "normal"),
            (.temporary, "temporary"),
            (.sparseFile, "sparseFile"),
            (.reparsePoint, "reparsePoint"),
            (.compressed, "compressed"),
            (.offline, "offline"),
            (.notContentIndexed, "notContentIndexed"),
            (.encrypted, "encrypted"),
        ], typeName: "SMBFileAttributes")
    }
}

/// An entry returned while reading an SMB directory.
public struct SMBDirectoryEntry: Equatable, CustomDebugStringConvertible, Sendable {
    /// The entry name.
    public let name: String

    /// Metadata for the entry.
    public let stat: SMBStat

    /// Creates a directory entry, for a cache, or for a client of your own.
    ///
    /// - Parameters:
    ///   - name: The entry name.
    ///   - stat: Metadata for the entry.
    public init(name: String, stat: SMBStat) {
        self.name = name
        self.stat = stat
    }

    /// Creates a public directory entry from a bridge value.
    init(_ bridgeValue: Bridge.DirectoryEntry) {
        name = bridgeValue.name
        stat = SMBStat(bridgeValue.stat)
    }

    public var debugDescription: String {
        "SMBDirectoryEntry(name: \(name), stat: \(stat.debugDescription))"
    }
}

/// Components parsed from an SMB URL.
public struct SMBParsedURL: Equatable, CustomDebugStringConvertible, Sendable {
    /// The domain component, if present.
    public let domain: String?

    /// The user component, if present.
    public let user: String?

    /// The server component.
    public let server: String

    /// The share component.
    public let share: String

    /// The path component, relative to the share root.
    public let path: String?

    /// Creates a public parsed URL value from a bridge value.
    init(_ bridgeValue: Bridge.SMB2URL) {
        domain = bridgeValue.domain
        user = bridgeValue.user
        server = bridgeValue.server
        share = bridgeValue.share
        path = bridgeValue.path
    }

    public var debugDescription: String {
        "SMBParsedURL(domain: \(String(describing: domain)), user: \(String(describing: user)), server: \(server), share: \(share), path: \(String(describing: path)))"
    }
}
