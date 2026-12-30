#if canImport(Android)
    import Android
#endif
import Foundation
import SMB2
import SMB2.Raw

// The metadata of items, decoded and encoded here because libsmb2 keeps dates to the microsecond, and servers to a
// tenth of that.

extension Bridge {
    // MARK: - Dates

    /// A moment as servers keep it: how many times 100 nanoseconds have passed since the start of 1601, in UTC
    /// (`FILETIME`, MS-DTYP 2.3.3).
    struct FileTime: Hashable, Sendable {
        let rawValue: UInt64

        private static let unitsPerSecond = 10_000_000

        /// Whole seconds since the Unix epoch, rounded down.
        var seconds: Int64 {
            Int64(rawValue / UInt64(Self.unitsPerSecond)) - 11_644_473_600
        }

        /// The nanoseconds after ``seconds``.
        var nanoseconds: UInt64 {
            rawValue % UInt64(Self.unitsPerSecond) * 100
        }

        init(rawValue: UInt64) {
            self.rawValue = rawValue
        }

        /// Returns `nil` for a date that servers cannot keep, among them the very start of 1601: as a file time it is
        /// zero, which sets no time.
        init?(_ date: Date) {
            // `Date` counts from 2001, so this loses nothing of it.
            let interval = date.timeIntervalSinceReferenceDate
            let seconds = interval.rounded(.down)
            guard let wholeSeconds = Int64(exactly: seconds) else { return nil }
            let (secondsSince1601, didOverflow) = wholeSeconds.addingReportingOverflow(12_622_780_800)
            let (units, unitsDidOverflow) = secondsSince1601
                .multipliedReportingOverflow(by: Int64(Self.unitsPerSecond))
            let fraction = Int64(((interval - seconds) * Double(Self.unitsPerSecond)).rounded())
            let (value, valueDidOverflow) = units.addingReportingOverflow(fraction)
            guard !didOverflow, !unitsDidOverflow, !valueDidOverflow, value > 0 else { return nil }
            rawValue = UInt64(value)
        }
    }

    // MARK: - Metadata

    /// What an item is.
    enum NodeType: Equatable, Sendable {
        case file
        case directory
        case link
        case fifo
        case characterDevice
        case blockDevice
        case socket

        /// Tells what an item is from its attributes and, for a reparse point, its tag (MS-FSCC 2.1.2.1).
        ///
        /// Most tags are private data of a file system driver, for example for deduplication or cloud storage, and such
        /// a file is read and written as usual. Only the tags of an item that stands for another one make it a link,
        /// which a tag without a name here says with a bit of its own.
        init(attributes: FileAttributes, reparseTag: UInt32) {
            let plainType: Self = attributes.contains(.directory) ? .directory : .file
            guard attributes.contains(.reparsePoint) else {
                self = plainType
                return
            }
            let isNameSurrogate = reparseTag & 0x2000_0000 != 0
            self = switch reparseTag {
            // The server did not say which tag it is.
            case 0: .link
            // A symbolic link, a mount point, and a symbolic link of WSL.
            case 0xA000_000C, 0xA000_0003, 0xA000_001D: .link
            case 0x8000_0023: .socket
            case 0x8000_0024: .fifo
            case 0x8000_0025: .characterDevice
            case 0x8000_0026: .blockDevice
            default: isNameSurrogate ? .link : plainType
            }
        }
    }

    /// The metadata of an item.
    struct Stat: Equatable, Sendable {
        let attributes: FileAttributes
        /// `0` when the item is not a reparse point, or when the server did not report its tag.
        var reparseTag: UInt32 = 0
        /// `0` in the entry of a directory, which has none.
        var linkCount: UInt32 = 0
        let inode: UInt64
        let size: FileSize
        let creationTime: FileTime
        let accessTime: FileTime
        let modificationTime: FileTime
        let changeTime: FileTime

        var type: NodeType {
            NodeType(attributes: attributes, reparseTag: reparseTag)
        }
    }

    /// Returns the metadata of an open file. Stats requested together overlap.
    static func fileStatistics(context: Context, file: FileHandle) async throws -> Stat {
        try await ask(context: context, requestCount: 2) { context in
            let compound = try Compound(context: context, operation: "stat", file: file)
            return try (compound, compound.queryStat())
        }
    }

    /// Builds the compound that asks for the metadata of the item at a path.
    ///
    /// - Parameter options: ``CreateOptions/openReparsePoint`` for that of a link itself.
    private static func statCompound(
        context: Context,
        path: String,
        options: CreateOptions = []
    ) throws -> (compound: Compound, answer: () throws -> Stat) {
        let compound = try Compound(
            context: context,
            operation: "stat",
            opening: OpenRequest(path: path, access: .readAttributes, options: options)
        )
        let stat = try compound.queryStat()
        try compound.close()
        return (compound, stat)
    }

    /// Returns the metadata of the item at a path, or of what it leads to if it is a link. Stats requested together
    /// overlap.
    static func fileStatistics(context: Context, path: String) async throws -> Stat {
        try await ask(context: context, path: path, requestCount: 4) { context, path in
            try statCompound(context: context, path: path)
        }
    }

    /// Returns the metadata of the item at a path. That of a link is its own, whatever it leads to.
    static func itemStatistics(context: Context, path: String) async throws -> Stat {
        try await ask(context: context, path: path, requestCount: 4) { context, path in
            try statCompound(context: context, path: path, options: .openReparsePoint)
        }
    }

    /// Returns the metadata of the item at a path. That of a link is its own only if the server does not follow it.
    static func fileStatisticsLeavingLinks(context: Context, path: String) async throws -> Stat {
        do {
            return try await ask(
                context: context,
                path: path,
                followsLastLink: false,
                requestCount: 4
            ) { context, path in
                try statCompound(context: context, path: path)
            }
        }
        catch let error as SMBError where error.ntStatus == .stoppedOnSymlink {
            return try await itemStatistics(context: context, path: path)
        }
    }

    /// Returns the metadata of the item at a path, or of what it leads to. Must run alone on the context queue.
    static func _fileStatistics(context: Context, path: String) throws -> Stat {
        try runFollowingLinks(path: path) { try statCompound(context: context, path: $0) }
    }

    /// Whether the item at a path is a link, instead of what it leads to. Must run alone on the context queue.
    static func _isLink(context: Context, path: String) throws -> Bool {
        try runFollowingLinks(path: path) {
            try statCompound(context: context, path: $0, options: .openReparsePoint)
        }.type == .link
    }

    // MARK: - Dates and Attributes

    /// Sets the dates and the attributes of an item, leaving those that are `nil` as they are.
    static func setStats(
        context: Context,
        path: String,
        creationTime: Date? = nil,
        lastAccessTime: Date? = nil,
        lastWriteTime: Date? = nil,
        changeTime: Date? = nil,
        fileAttributes: FileAttributes? = nil
    ) async throws {
        let operation = "setStats"
        let information = try basicInformation(
            dates: [creationTime, lastAccessTime, lastWriteTime, changeTime],
            fileAttributes: fileAttributes,
            operation: operation
        )
        try await perform(context: context) {
            try runFollowingLinks(path: path) { path in
                let compound = try Compound(
                    context: context,
                    operation: operation,
                    opening: OpenRequest(path: path, access: .writeAttributes)
                )
                try compound.set(.file(.basic), to: information)
                try compound.close()
                return (compound, {
                })
            }
        }
    }

    /// Encodes `FileBasicInformation` (MS-FSCC 2.4.7).
    ///
    /// - Parameter dates: The creation, last access, last write and change dates.
    static func basicInformation(
        dates: [Date?],
        fileAttributes: FileAttributes?,
        operation: String
    ) throws -> Data {
        var information = Data()
        for date in dates {
            guard let date else {
                // Leaves the date as it is.
                information.appendLittleEndian(UInt64.max)
                continue
            }
            guard let time = FileTime(date) else {
                throw SMBError.posix(
                    code: POSIXErrorCode.EINVAL.rawValue,
                    operation: operation,
                    message: "Date cannot be represented as an SMB file time"
                )
            }
            information.appendLittleEndian(time.rawValue)
        }
        // Zero leaves the attributes as they are.
        information.appendLittleEndian(fileAttributes?.rawValue ?? 0)
        information.appendLittleEndian(UInt32(0))
        return information
    }

    /// Returns the file attributes for a path.
    static func fileAttributes(context: Context, path: String) async throws -> FileAttributes {
        try await ask(context: context, path: path, requestCount: 3) { context, path in
            let compound = try Compound(
                context: context,
                operation: "getFileAttributes",
                opening: OpenRequest(path: path, access: .readAttributes)
            )
            let attributes = try compound.query(.file(.basic)) { reply in
                try FileAttributes(rawValue: reply.integer(at: 32))
            }
            try compound.close()
            return (compound, attributes.get)
        }
    }
}

// MARK: - Decoding

private extension Bridge.Compound {
    /// Asks for the metadata of the item. Returns the closure that gives it once the compound has finished.
    func queryStat() throws -> () throws -> Bridge.Stat {
        // The required query goes first, so that no server drops it because the other one failed. Its reply ends with
        // the path of the item, which nobody needs, so it does not matter if it is cut.
        let stat = try query(.file(.all), acceptsPartialReply: true, decode: Bridge.Stat.init(allInformation:))
        let tag = try query(.file(.attributeTag), isRequired: false) { try $0.integer(at: 4, as: UInt32.self) }
        return {
            var stat = try stat.get()
            if stat.attributes.contains(.reparsePoint) {
                stat.reparseTag = (try? tag.get()) ?? 0
            }
            return stat
        }
    }
}

extension Bridge.Stat {
    /// Decodes `FileAllInformation` (MS-FSCC 2.4.2), which has everything but the reparse tag.
    init(allInformation reply: Bridge.ReplyReader) throws {
        try self.init(
            attributes: Bridge.FileAttributes(rawValue: reply.integer(at: 32)),
            linkCount: reply.integer(at: 56),
            inode: reply.integer(at: 64),
            size: reply.integer(at: 48),
            creationTime: Bridge.FileTime(rawValue: reply.integer(at: 0)),
            accessTime: Bridge.FileTime(rawValue: reply.integer(at: 8)),
            modificationTime: Bridge.FileTime(rawValue: reply.integer(at: 16)),
            changeTime: Bridge.FileTime(rawValue: reply.integer(at: 24))
        )
    }
}
