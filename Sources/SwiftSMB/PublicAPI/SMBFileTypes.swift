#if canImport(Android)
    import Android
#endif
import Foundation

public extension SMBFile {
    /// Origins used when seeking in a file.
    enum SeekOrigin: Equatable, Hashable, Sendable {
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
    }

    /// The type of byte-range lock to acquire.
    enum LockMode: Equatable, Hashable, Sendable {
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
    enum OpLock: Equatable, Hashable, Sendable {
        /// Caching states for an SMB3 lease.
        ///
        /// These flags control which data the client may cache locally when a lease is granted.
        public struct LeaseState: OptionSet, Equatable, Hashable, Sendable {
            /// The raw lease state bitfield.
            public let rawValue: UInt32

            /// The client may cache reads.
            public static let readCaching = LeaseState(rawValue: 0x01)

            /// The client may cache handles (keeps the file open on the server).
            public static let handleCaching = LeaseState(rawValue: 0x02)

            /// The client may cache writes.
            public static let writeCaching = LeaseState(rawValue: 0x04)

            /// Creates a lease state from a raw bitfield.
            public init(rawValue: UInt32) {
                self.rawValue = rawValue
            }

            /// The bridge representation for this lease state.
            var bridgeValue: Bridge.LeaseState {
                .init(rawValue: rawValue)
            }
        }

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
        case lease(LeaseState)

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

    /// How a file is opened: what it is opened for, and what happens if it exists or doesn't.
    ///
    /// The flags must include ``read``, ``write``, or both.
    struct OpenFlags: OptionSet, Equatable, Hashable, Sendable {
        /// The raw flag bitfield.
        public let rawValue: UInt32

        /// Open the file for reading.
        public static let read = OpenFlags(rawValue: 1 << 0)

        /// Open the file for writing.
        public static let write = OpenFlags(rawValue: 1 << 1)

        /// Append writes to the end of the file.
        ///
        /// It needs ``write`` too. Each write refreshes the file's current length. Writers on separate connections must
        /// coordinate access, for example with an exclusive file lock, to prevent concurrent append writes from
        /// overlapping.
        public static let append = OpenFlags(rawValue: 1 << 2)

        /// Create the file if it does not exist.
        public static let create = OpenFlags(rawValue: 1 << 3)

        /// Truncate the file when opening it.
        public static let truncate = OpenFlags(rawValue: 1 << 4)

        /// Fail if the file already exists. Use it with ``create``.
        public static let exclusive = OpenFlags(rawValue: 1 << 5)

        /// Open the file in synchronous mode.
        public static let synchronous = OpenFlags(rawValue: 1 << 6)

        /// Creates open flags from a raw bitfield.
        public init(rawValue: UInt32) {
            self.rawValue = rawValue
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

            let mapping: [(flag: OpenFlags, option: Bridge.OpenOptions)] = [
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

    /// What other opens of a file may do while it is open.
    ///
    /// The server holds every open of the file to it, whichever client it comes from: one that asks for something the
    /// file doesn't share fails with ``SMBStatus/sharingViolation``. It works both ways, so opening a file also fails
    /// when an earlier open of it does something that `sharing` leaves out.
    struct Sharing: OptionSet, Equatable, Hashable, Sendable {
        /// The raw sharing bitfield.
        public let rawValue: UInt32

        /// Others may open the file for reading.
        public static let read = Sharing(rawValue: 0x01)

        /// Others may open the file for writing.
        public static let write = Sharing(rawValue: 0x02)

        /// Others may rename or delete the file.
        ///
        /// A file deleted while it is open can still be read and written through the handles it has, and is gone once
        /// the last one closes.
        public static let delete = Sharing(rawValue: 0x04)

        /// Creates a sharing mode from a raw bitfield.
        public init(rawValue: UInt32) {
            self.rawValue = rawValue
        }

        /// The bridge representation of this sharing mode.
        var bridgeValue: Bridge.ShareAccess {
            .init(rawValue: rawValue)
        }
    }

    /// A named stream of a file or directory: data kept under a name of its own, beside the contents of the file.
    ///
    /// Windows and macOS keep data about a file this way, such as where it was downloaded from. A file is copied with
    /// its streams only by programs that know about them.
    ///
    /// ``SMBClient/streams(path:)`` lists the streams of an item, and
    /// ``SMBClient/openFile(_:path:stream:sharing:opLock:)`` opens one.
    struct NamedStream: Equatable, Hashable, Sendable {
        /// The name of the stream, without the name of its file.
        public let name: String

        /// The size of the stream, in bytes.
        public let size: FileSize

        /// Creates a stream description, for a client of your own.
        public init(name: String, size: FileSize) {
            self.name = name
            self.size = size
        }
    }
}
