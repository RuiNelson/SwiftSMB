#if canImport(Android)
    import Android
#endif
import Foundation
import SMB2

extension Bridge {
    /// A libsmb2 context and the serial queue that owns it.
    ///
    /// libsmb2 contexts are not safe to service concurrently, so once a context is shared every call that touches `raw`
    /// runs on `queue` (see ``Bridge/perform(on:_:)``). Different contexts run in parallel.
    final class Context: @unchecked Sendable {
        let raw: UnsafeMutablePointer<smb2_context>

        /// The serial queue that owns `raw`.
        let queue = DispatchQueue(label: "com.ruinelson.SwiftSMB.bridge.context")

        /// The batch overlapped requests can still join, or `nil`. Everything is enqueued on `queue` under this lock,
        /// by
        /// ``enqueue(_:)`` and ``enqueueOverlapped(_:)``, so requests run in the order they were made.
        let protectedOpenBatch = Protected<OverlappedBatch?>(nil, label: "com.ruinelson.SwiftSMB.bridge.context.batch")

        /// Whether `raw` has not been destroyed yet. Mutated on `queue`, and safe to observe from public handles.
        private let protectedLiveness = Protected(true, label: "com.ruinelson.SwiftSMB.bridge.context.liveness")
        var isAlive: Bool {
            get { protectedLiveness.current }
            set { protectedLiveness.current = newValue }
        }

        /// Whether the context is being shut down. Set before the shutdown is enqueued, so that a request waiting on
        /// the server, such as a blocking lock, is withdrawn instead of holding the shutdown back. Never cleared.
        private let protectedIsClosing = Protected(false, label: "com.ruinelson.SwiftSMB.bridge.context.closing")
        var isClosing: Bool {
            protectedIsClosing.current
        }

        /// Marks the context as being shut down.
        func markClosing() {
            protectedIsClosing.current = true
        }

        /// Open files, which have a C allocation owned by this context. Confined to `queue`.
        var fileHandles: [ObjectIdentifier: FileHandle] = [:]

        /// Receives the oplock and lease breaks the server sends. Confined to `queue`.
        var opLockBreakHandler: OpLockBreakHandler?

        /// The time of the snapshot that the context reads, or `nil` if it reads the share as it is.
        let snapshot: FileTime?

        init(raw: UnsafeMutablePointer<smb2_context>, snapshot: FileTime? = nil) {
            self.raw = raw
            self.snapshot = snapshot
        }

        // The `smb2_context` fields libsmb2 has no accessor for. Like `raw`, they are confined to `queue`.

        /// The command timeout, in seconds; `0` means none.
        var commandTimeoutSeconds: Int32 {
            raw.pointee.timeout
        }

        /// Whether a TCP connection is established, rather than still being attempted.
        var hasConnectedSocket: Bool {
            isValidSocket(raw.pointee.fd)
        }

        /// The signing negotiation flags configured with `smb2_set_security_mode`.
        var configuredSecurityMode: SecurityMode {
            .init(rawValue: raw.pointee.security_mode)
        }

        /// Hands `body` the output buffer of the reply whose callback is running, as it was received.
        ///
        /// libsmb2 keeps the vectors of a reply until its callback returns: from `header_iov`, the header, the fixed
        /// part and the variable part. The buffer is empty when the reply has none, or when it is not wholly inside the
        /// variable part.
        ///
        /// - Parameters:
        ///   - offset: Where the buffer is, from the start of the SMB2 header.
        ///   - count: The length of the buffer.
        ///   - replySize: The size of the reply that libsmb2 checks (`SMB2_…_REPLY_SIZE`), which tells how long its
        /// fixed part is.
        func withReceivedOutputBuffer<Result>(
            offset: Int,
            count: Int,
            replySize: Int32,
            _ body: (UnsafeRawBufferPointer) throws -> Result
        ) rethrows -> Result {
            let empty = UnsafeRawBufferPointer(start: nil, count: 0)
            let headerLength = 64
            let fixedLength = Int(replySize) & ~1
            let index = Int(raw.pointee.header_iov) + 2
            let start = offset - headerLength - fixedLength
            guard index < Int(raw.pointee.in.niov), index < Int(SMB2_MAX_VECTORS), start >= 0, count > 0 else {
                return try body(empty)
            }
            let variable = withUnsafeBytes(of: &raw.pointee.in.iov) {
                $0.bindMemory(to: smb2_iovec.self)[index]
            }
            let length = Int(clamping: variable.len)
            guard let base = variable.buf, start <= length, count <= length - start else {
                return try body(empty)
            }
            return try body(UnsafeRawBufferPointer(start: base + start, count: count))
        }

        /// Clears the last error string, so a later failure is not reported with it.
        func clearErrorString() {
            withUnsafeMutableBytes(of: &raw.pointee.error_string) { $0[0] = 0 }
        }

        /// Clears the last error string and NT status, which libsmb2 keeps until another failure overwrites them.
        func clearError() {
            raw.pointee.nterror = 0
            clearErrorString()
        }
    }

    /// A file handle whose liveness is confined to its context queue.
    final class FileHandle: @unchecked Sendable {
        private var raw: OpaquePointer?
        let appendsWrites: Bool
        /// Whether the path the file was opened at is a symbolic link that the server left to the client to follow.
        let isLinkTarget: Bool

        init(raw: OpaquePointer, appendsWrites: Bool = false, isLinkTarget: Bool = false) {
            self.raw = raw
            self.appendsWrites = appendsWrites
            self.isLinkTarget = isLinkTarget
        }

        func requireRaw() throws -> OpaquePointer {
            guard let raw else {
                throw SMBMisuseError.fileUsedAfterClosing
            }
            return raw
        }

        /// Marks the handle closed before its C storage can be freed. Must run on the context queue.
        func takeRaw() -> OpaquePointer? {
            defer { raw = nil }
            return raw
        }
    }

    struct FileID: Hashable, Sendable {
        var raw: smb2_file_id

        static let allOnes = FileID((
            0xFF,
            0xFF,
            0xFF,
            0xFF,
            0xFF,
            0xFF,
            0xFF,
            0xFF,
            0xFF,
            0xFF,
            0xFF,
            0xFF,
            0xFF,
            0xFF,
            0xFF,
            0xFF
        ))

        init(_ raw: smb2_file_id) {
            self.raw = raw
        }

        static func == (lhs: FileID, rhs: FileID) -> Bool {
            withUnsafeBytes(of: lhs.raw) { lhsBytes in
                withUnsafeBytes(of: rhs.raw) { rhsBytes in
                    lhsBytes.elementsEqual(rhsBytes)
                }
            }
        }

        func hash(into hasher: inout Hasher) {
            withUnsafeBytes(of: raw) { hasher.combine(bytes: $0) }
        }
    }

    enum AuthenticationMethod: Equatable, Sendable {
        case automatic
        case ntlmssp
        case kerberos

        var rawValue: Int32 {
            switch self {
            case .automatic:
                Int32(SMB2_SEC_UNDEFINED.rawValue)
            case .ntlmssp:
                Int32(SMB2_SEC_NTLMSSP.rawValue)
            case .kerberos:
                Int32(SMB2_SEC_KRB5.rawValue)
            }
        }
    }

    struct SecurityMode: OptionSet, Equatable, Sendable {
        let rawValue: UInt16

        static let signingEnabled = SecurityMode(rawValue: UInt16(SMB2_NEGOTIATE_SIGNING_ENABLED))
        static let signingRequired = SecurityMode(rawValue: UInt16(SMB2_NEGOTIATE_SIGNING_REQUIRED))
    }

    enum OpenAccessMode: Equatable, Sendable {
        case readOnly
        case writeOnly
        case readWrite
    }

    struct OpenOptions: OptionSet, Equatable, Sendable {
        let rawValue: Int32

        static let synchronous = OpenOptions(rawValue: 1 << 0)
        static let create = OpenOptions(rawValue: 1 << 1)
        static let exclusive = OpenOptions(rawValue: 1 << 2)
        static let truncate = OpenOptions(rawValue: 1 << 3)
        static let append = OpenOptions(rawValue: 1 << 4)
        static let directory = OpenOptions(rawValue: 1 << 5)
    }

    struct OpenFlags: Equatable, Sendable {
        let accessMode: OpenAccessMode
        let options: OpenOptions

        init(
            _ accessMode: OpenAccessMode = .readOnly,
            options: OpenOptions = []
        ) {
            self.accessMode = accessMode
            self.options = options
        }
    }

    /// How a server-side copy opens its destination.
    enum CopyDestination: Equatable, Sendable {
        /// Creates the destination and fails with `STATUS_OBJECT_NAME_COLLISION` if it exists (`FILE_CREATE`). The copy
        /// owns the file, so giving it up removes it.
        case createNew
        /// Truncates an existing destination and fails with `STATUS_OBJECT_NAME_NOT_FOUND` if there is none
        /// (`FILE_OVERWRITE`), so it never creates a file it would not own.
        case replaceExisting

        var openOptions: OpenOptions {
            switch self {
            case .createNew: [.create, .exclusive]
            case .replaceExisting: [.truncate]
            }
        }
    }

    /// The dialects a context offers when it negotiates (`smb2_negotiate_version` / `swiftsmb_set_min_version`).
    enum DialectPreference: Equatable, Sendable {
        case any
        case anySMB2
        case anySMB3
        case atLeast(DialectRevision)
        case smb2_02
        case smb2_10
        case smb3_00
        case smb3_02
        case smb3_11

        var rawValue: smb2_negotiate_version {
            switch self {
            case .any: SMB2_VERSION_ANY
            case .anySMB2: SMB2_VERSION_ANY2
            case .anySMB3: SMB2_VERSION_ANY3
            case let .atLeast(minimum): minimum.negotiateVersion
            case .smb2_02: SMB2_VERSION_0202
            case .smb2_10: SMB2_VERSION_0210
            case .smb3_00: SMB2_VERSION_0300
            case .smb3_02: SMB2_VERSION_0302
            case .smb3_11: SMB2_VERSION_0311
            }
        }
    }

    /// The dialect revision a context negotiated (MS-SMB2 2.2.4 `DialectRevision`), `0` before it connects.
    struct DialectRevision: RawRepresentable, Hashable, CustomStringConvertible, Sendable {
        let rawValue: UInt16

        static let smb2_02 = DialectRevision(rawValue: UInt16(SMB2_VERSION_0202.rawValue))
        static let smb2_10 = DialectRevision(rawValue: UInt16(SMB2_VERSION_0210.rawValue))
        static let smb3_00 = DialectRevision(rawValue: UInt16(SMB2_VERSION_0300.rawValue))
        static let smb3_02 = DialectRevision(rawValue: UInt16(SMB2_VERSION_0302.rawValue))
        static let smb3_11 = DialectRevision(rawValue: UInt16(SMB2_VERSION_0311.rawValue))

        /// Whether this is an SMB 3 dialect.
        var isSMB3: Bool {
            rawValue >= Self.smb3_00.rawValue
        }

        /// The corresponding `smb2_negotiate_version` constant.
        var negotiateVersion: smb2_negotiate_version {
            switch self {
            case .smb2_02: SMB2_VERSION_0202
            case .smb2_10: SMB2_VERSION_0210
            case .smb3_00: SMB2_VERSION_0300
            case .smb3_02: SMB2_VERSION_0302
            case .smb3_11: SMB2_VERSION_0311
            default: SMB2_VERSION_ANY
            }
        }

        var description: String {
            switch self {
            case .smb2_02: "SMB 2.0.2"
            case .smb2_10: "SMB 2.1"
            case .smb3_00: "SMB 3.0"
            case .smb3_02: "SMB 3.0.2"
            case .smb3_11: "SMB 3.1.1"
            default: "SMB 0x\(String(rawValue, radix: 16, uppercase: true))"
            }
        }
    }

    /// What a connection requires of the dialect the server negotiates.
    enum DialectRequirement: Equatable, CustomStringConvertible, Sendable {
        case atLeast(DialectRevision)
        case exact(DialectRevision)

        /// Whether `negotiated` is acceptable.
        func isMet(by negotiated: DialectRevision) -> Bool {
            switch self {
            case let .atLeast(minimum): negotiated.rawValue >= minimum.rawValue
            case let .exact(dialect): negotiated == dialect
            }
        }

        var description: String {
            switch self {
            case let .atLeast(minimum): "\(minimum) or newer"
            case let .exact(dialect): "\(dialect)"
            }
        }
    }

    /// Windows file attributes (MS-FSCC 2.6), as the server reports them.
    struct FileAttributes: OptionSet, Hashable, Sendable {
        let rawValue: UInt32

        static let readOnly = FileAttributes(rawValue: 0x0000_0001)
        static let hidden = FileAttributes(rawValue: 0x0000_0002)
        static let system = FileAttributes(rawValue: 0x0000_0004)
        static let directory = FileAttributes(rawValue: 0x0000_0010)
        static let archive = FileAttributes(rawValue: 0x0000_0020)
        static let normal = FileAttributes(rawValue: 0x0000_0080)
        static let reparsePoint = FileAttributes(rawValue: 0x0000_0400)
    }

    enum OpLockLevel: UInt8, Equatable, Sendable {
        case none = 0x00
        case levelII = 0x01
        case exclusive = 0x08
        case batch = 0x09
        case lease = 0xFF
    }

    struct LeaseState: OptionSet, Equatable, Sendable {
        let rawValue: UInt32

        static let readCaching = LeaseState(rawValue: 0x01)
        static let handleCaching = LeaseState(rawValue: 0x02)
        static let writeCaching = LeaseState(rawValue: 0x04)
    }

    enum ShareEnumerationLevel: Equatable, Sendable {
        case namesOnly
        case detailed
        case full

        var rawValue: smb2_share_info_level {
            switch self {
            case .namesOnly:
                SMB2_SHARE_INFO_0
            case .detailed:
                SMB2_SHARE_INFO_1
            case .full:
                SMB2_SHARE_INFO_2
            }
        }
    }

    enum ShareKind: Equatable, Hashable, Sendable {
        case diskTree
        case printQueue
        case device
        case ipc
        case unknown(UInt32)

        init(rawValue: UInt32) {
            switch rawValue & 0x0000_0003 {
            case UInt32(SMB2_SHARE_TYPE_DISKTREE):
                self = .diskTree
            case UInt32(SMB2_SHARE_TYPE_PRINTQ):
                self = .printQueue
            case UInt32(SMB2_SHARE_TYPE_DEVICE):
                self = .device
            case UInt32(SMB2_SHARE_TYPE_IPC):
                self = .ipc
            default:
                self = .unknown(rawValue & 0x0000_0003)
            }
        }
    }

    struct ShareAttributes: OptionSet, Equatable, Hashable, Sendable {
        let rawValue: UInt32

        static let temporary = ShareAttributes(rawValue: UInt32(SMB2_SHARE_TYPE_TEMPORARY))
        static let hidden = ShareAttributes(rawValue: UInt32(SMB2_SHARE_TYPE_HIDDEN))

        init(rawValue: UInt32) {
            self.rawValue = rawValue
        }

        init(rawShareType: UInt32) {
            rawValue = rawShareType & (Self.temporary.rawValue | Self.hidden.rawValue)
        }
    }

    struct Share: Equatable, Hashable, Sendable {
        let name: String
        let kind: ShareKind?
        let attributes: ShareAttributes
        let remark: String?

        /// The share's path on the server. Only reported by `.full` enumeration.
        let path: String?

        /// The raw `shi2_permissions` bitfield. Only reported by `.full` enumeration.
        let permissions: UInt32?

        /// The limit on concurrent users, `nil` when the share has none. Only reported by `.full` enumeration.
        let maximumUsers: UInt32?

        /// The number of current users. Only reported by `.full` enumeration.
        let currentUsers: UInt32?

        init(
            name: String,
            kind: ShareKind?,
            attributes: ShareAttributes,
            remark: String?,
            path: String? = nil,
            permissions: UInt32? = nil,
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

        var isHidden: Bool {
            attributes.contains(.hidden)
        }

        var isTemporary: Bool {
            attributes.contains(.temporary)
        }
    }

    /// The version of the libsmb2 library linked into the process, from `smb2_get_libsmb2Version`.
    struct LibraryVersion: Equatable, Sendable {
        let major: UInt8
        let minor: UInt8
        let patch: UInt8

        init(_ version: smb2_libversion) {
            major = version.major_version
            minor = version.minor_version
            patch = version.patch_version
        }
    }

    /// What a filesystem supports (`FileSystemAttributes`, MS-FSCC 2.5.1).
    struct FilesystemFlags: OptionSet, Hashable, Sendable {
        let rawValue: UInt32
    }

    /// The filesystem that holds a path.
    struct VFSStat: Equatable, Sendable {
        let blockSize: FileSize
        let blocks: UInt64
        let freeBlocks: UInt64
        let availableBlocks: UInt64
        /// The volume serial number, `0` when the server does not report one.
        let filesystemID: UInt32
        /// Empty when the server does not report them.
        let flags: FilesystemFlags
        /// `0` when the server does not report it.
        let maximumNameLength: UInt32
        let volumeName: String?
        let filesystemName: String?

        /// `attributes` and `volume` are `nil` when the server refuses to report them.
        init(
            size: FilesystemSize,
            attributes: FilesystemAttributeInformation?,
            volume: FilesystemVolumeInformation?
        ) {
            blockSize = size.blockSize
            blocks = size.blocks
            freeBlocks = size.freeBlocks
            availableBlocks = size.availableBlocks
            filesystemID = volume?.serialNumber ?? 0
            flags = attributes?.flags ?? []
            maximumNameLength = attributes?.maximumNameLength ?? 0
            volumeName = volume?.volumeName
            filesystemName = attributes?.filesystemName
        }
    }

    struct NotifyChangeFlags: OptionSet, Equatable, Sendable {
        let rawValue: UInt16

        static let watchTree = NotifyChangeFlags(rawValue: UInt16(SMB2_CHANGE_NOTIFY_WATCH_TREE))
    }

    struct NotifyChangeFilter: OptionSet, Equatable, Sendable {
        let rawValue: UInt32

        static let fileName = NotifyChangeFilter(rawValue: UInt32(SMB2_CHANGE_NOTIFY_FILE_NOTIFY_CHANGE_FILE_NAME))
        static let directoryName =
            NotifyChangeFilter(rawValue: UInt32(SMB2_CHANGE_NOTIFY_FILE_NOTIFY_CHANGE_DIR_NAME))
        static let attributes =
            NotifyChangeFilter(rawValue: UInt32(SMB2_CHANGE_NOTIFY_FILE_NOTIFY_CHANGE_ATTRIBUTES))
        static let size = NotifyChangeFilter(rawValue: UInt32(SMB2_CHANGE_NOTIFY_FILE_NOTIFY_CHANGE_SIZE))
        static let lastWrite =
            NotifyChangeFilter(rawValue: UInt32(SMB2_CHANGE_NOTIFY_FILE_NOTIFY_CHANGE_LAST_WRITE))
        static let lastAccess =
            NotifyChangeFilter(rawValue: UInt32(SMB2_CHANGE_NOTIFY_FILE_NOTIFY_CHANGE_LAST_ACCESS))
        static let creation = NotifyChangeFilter(rawValue: UInt32(SMB2_CHANGE_NOTIFY_FILE_NOTIFY_CHANGE_CREATION))
        static let extendedAttributes =
            NotifyChangeFilter(rawValue: UInt32(SMB2_CHANGE_NOTIFY_FILE_NOTIFY_CHANGE_EA))
        static let security = NotifyChangeFilter(rawValue: UInt32(SMB2_CHANGE_NOTIFY_FILE_NOTIFY_CHANGE_SECURITY))
        static let streamName =
            NotifyChangeFilter(rawValue: UInt32(SMB2_CHANGE_NOTIFY_FILE_NOTIFY_CHANGE_STREAM_NAME))
        static let streamSize =
            NotifyChangeFilter(rawValue: UInt32(SMB2_CHANGE_NOTIFY_FILE_NOTIFY_CHANGE_STREAM_SIZE))
        static let streamWrite =
            NotifyChangeFilter(rawValue: UInt32(SMB2_CHANGE_NOTIFY_FILE_NOTIFY_CHANGE_STREAM_WRITE))

        static let all: NotifyChangeFilter = [
            .fileName,
            .directoryName,
            .attributes,
            .size,
            .lastWrite,
            .lastAccess,
            .creation,
            .extendedAttributes,
            .security,
            .streamName,
            .streamSize,
            .streamWrite,
        ]
    }

    enum NotifyChangeAction: Equatable, Sendable {
        case added
        case removed
        case modified
        case renamedOldName
        case renamedNewName
        case addedStream
        case removedStream
        case modifiedStream
        case unknown(UInt32)

        init(rawValue: UInt32) {
            switch rawValue {
            case UInt32(SMB2_NOTIFY_CHANGE_FILE_ACTION_ADDED):
                self = .added
            case UInt32(SMB2_NOTIFY_CHANGE_FILE_ACTION_REMOVED):
                self = .removed
            case UInt32(SMB2_NOTIFY_CHANGE_FILE_ACTION_MODIFIED):
                self = .modified
            case UInt32(SMB2_NOTIFY_CHANGE_FILE_ACTION_RENAMED_OLD_NAME):
                self = .renamedOldName
            case UInt32(SMB2_NOTIFY_CHANGE_FILE_ACTION_RENAMED_NEW_NAME):
                self = .renamedNewName
            case UInt32(SMB2_NOTIFY_CHANGE_FILE_ACTION_ADDED_STREAM):
                self = .addedStream
            case UInt32(SMB2_NOTIFY_CHANGE_FILE_ACTION_REMOVED_STREAM):
                self = .removedStream
            case UInt32(SMB2_NOTIFY_CHANGE_FILE_ACTION_MODIFIED_STREAM):
                self = .modifiedStream
            default:
                self = .unknown(rawValue)
            }
        }
    }

    struct NotifyChange: Equatable, Sendable {
        let action: NotifyChangeAction
        let name: String

        init(action: NotifyChangeAction, name: String) {
            self.action = action
            self.name = name
        }

        init(_ change: smb2_file_notify_change_information) {
            action = NotifyChangeAction(rawValue: change.action)
            name = change.name.map(String.init(cString:)) ?? ""
        }
    }

    typealias NotifyChangeHandler = @Sendable (Result<[NotifyChange], SMBError>) -> Void

    struct SMB2URL: Equatable, Sendable {
        let domain: String?
        let user: String?
        let server: String
        let share: String
        let path: String?

        init(_ url: smb2_url) {
            domain = url.domain.map(String.init(cString:))
            user = url.user.map(String.init(cString:))
            server = url.server.map(String.init(cString:)) ?? ""
            share = url.share.map(String.init(cString:)) ?? ""
            path = url.path.map(String.init(cString:))
        }
    }

    struct PendingRequest: Sendable {
        let state: PendingRequestState

        /// The request's MessageId, used to withdraw it with an SMB2 CANCEL.
        let messageID: UInt64
    }

    final class PendingRequestState: @unchecked Sendable {
        let operation: String
        let handler: NotifyChangeHandler

        private let lock = NSLock()
        private var isFinished = false

        init(
            operation: String,
            handler: @escaping NotifyChangeHandler
        ) {
            self.operation = operation
            self.handler = handler
        }

        /// Whether the request was neither cancelled nor completed yet.
        var isPending: Bool {
            lock.lock()
            defer { lock.unlock() }
            return !isFinished
        }

        /// Marks the request cancelled, so that its eventual completion does not call `handler`.
        ///
        /// - Returns: Whether the request had not completed yet.
        @discardableResult
        func cancel() -> Bool {
            lock.lock()
            defer { lock.unlock() }

            let wasPending = !isFinished
            isFinished = true
            return wasPending
        }

        /// Marks the request completed and returns `handler`, or `nil` if it was already cancelled or completed.
        func complete() -> NotifyChangeHandler? {
            lock.lock()
            defer { lock.unlock() }

            guard !isFinished else {
                return nil
            }

            isFinished = true
            return handler
        }
    }
}
