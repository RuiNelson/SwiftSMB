import Foundation

/// Origins used when seeking in a file.
public enum SMBSeekOrigin: Equatable, Sendable {
    /// Seek relative to the beginning of the file.
    case start

    /// Seek relative to the current file offset.
    case current

    /// Seek relative to the end of the file.
    case end

    /// The POSIX `whence` value for this origin.
    var bridgeValue: Int32 {
        switch self {
        case .start:
            SEEK_SET
        case .current:
            SEEK_CUR
        case .end:
            SEEK_END
        }
    }

    public var debugDescription: String {
        .init(reflecting: self)
    }
}

/// The type of byte-range lock to acquire.
public enum SMBLockMode: Sendable {
    /// A shared (read) lock that allows other opens to read or take shared locks on the same range, but blocks
    /// writes.
    case shared

    /// An exclusive (write) lock that blocks other opens from reading, writing, or locking the same range.
    case exclusive
}

/// Opportunistic lock levels that can be requested when opening a file.
///
/// OpLocks allow the client to cache data locally, reducing network round trips. The server may grant a lower
/// level than requested.
public enum SMBOpLock: Sendable, Equatable {
    /// No oplock requested.
    case none

    /// Level II (shared) oplock — multiple readers can cache.
    case levelII

    /// Exclusive oplock — only one client may have the file open.
    case exclusive

    /// Batch oplock — like exclusive but also allows the client to pretend-closed the file without actually
    /// closing it.
    case batch

    /// Lease — SMB3 leasing with fine-grained caching states.
    case lease(SMBLeaseState)

    /// The bridge oplock level for this oplock request.
    var bridgeValue: Bridge.OpLockLevel {
        switch self {
        case .none:
            .none
        case .levelII:
            .levelII
        case .exclusive:
            .exclusive
        case .batch:
            .batch
        case .lease:
            .lease
        }
    }
}

/// Caching states for an SMB3 lease.
///
/// These flags control which data the client may cache locally when a lease is granted.
public struct SMBLeaseState: OptionSet, Sendable, Equatable, CustomDebugStringConvertible {
    /// The raw lease state bitfield.
    public let rawValue: UInt32

    /// The client may cache reads.
    public static let readCaching = SMBLeaseState(rawValue: 0x01)

    /// The client may cache handles (keeps the file open on the server).
    public static let handleCaching = SMBLeaseState(rawValue: 0x02)

    /// The client may cache writes.
    public static let writeCaching = SMBLeaseState(rawValue: 0x04)

    /// Creates a lease state from a raw bitfield.
    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public var debugDescription: String {
        describeFlags([
            (.readCaching, "readCaching"),
            (.handleCaching, "handleCaching"),
            (.writeCaching, "writeCaching"),
        ], typeName: "SMBLeaseState")
    }

    /// The bridge representation for this lease state.
    var bridgeValue: Bridge.LeaseState {
        .init(rawValue: rawValue)
    }
}

/// How a file is opened: what it is opened for, and what happens if it exists or doesn't.
///
/// The flags must include ``read``, ``write``, or both.
public struct SMBOpenFlags: OptionSet, Equatable, Hashable, CustomDebugStringConvertible, Sendable {
    /// The raw flag bitfield.
    public let rawValue: UInt32

    /// Open the file for reading.
    public static let read = SMBOpenFlags(rawValue: 1 << 0)

    /// Open the file for writing.
    public static let write = SMBOpenFlags(rawValue: 1 << 1)

    /// Append writes to the end of the file.
    ///
    /// It needs ``write`` too. Each write refreshes the file's current length. Writers on separate connections must
    /// coordinate access, for example with an exclusive file lock, to prevent concurrent append writes from
    /// overlapping.
    public static let append = SMBOpenFlags(rawValue: 1 << 2)

    /// Create the file if it does not exist.
    public static let create = SMBOpenFlags(rawValue: 1 << 3)

    /// Truncate the file when opening it.
    public static let truncate = SMBOpenFlags(rawValue: 1 << 4)

    /// Fail if the file already exists. Use it with ``create``.
    public static let exclusive = SMBOpenFlags(rawValue: 1 << 5)

    /// Open the file in synchronous mode.
    public static let synchronous = SMBOpenFlags(rawValue: 1 << 6)

    /// Creates open flags from a raw bitfield.
    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public var debugDescription: String {
        describeFlags([
            (.read, "read"),
            (.write, "write"),
            (.append, "append"),
            (.create, "create"),
            (.truncate, "truncate"),
            (.exclusive, "exclusive"),
            (.synchronous, "synchronous"),
        ], typeName: "SMBOpenFlags")
    }

    /// The bridge representation of these flags, or `nil` if they include neither ``read`` nor ``write``.
    var bridgeValue: Bridge.OpenFlags? {
        let accessMode: Bridge.OpenAccessMode
        switch (contains(.read), contains(.write)) {
        case (true, true): accessMode = .readWrite
        case (true, false): accessMode = .readOnly
        case (false, true): accessMode = .writeOnly
        case (false, false): return nil
        }

        let mapping: [(flag: SMBOpenFlags, option: Bridge.OpenOptions)] = [
            (.append, .append),
            (.create, .create),
            (.truncate, .truncate),
            (.exclusive, .exclusive),
            (.synchronous, .synchronous),
        ]
        var options = Bridge.OpenOptions()
        for (flag, option) in mapping where contains(flag) {
            options.insert(option)
        }
        return Bridge.OpenFlags(accessMode, options: options)
    }
}
