@testable import SwiftSMB
import Foundation
import Testing

/// The metadata of items as it travels (MS-FSCC 2.4.2, 2.4.7 and 2.4.18), and what is made of it.
struct StatDecodingTests {
    // MARK: Dates

    @Test("a file time counts tenths of a microsecond from 1601", arguments: [
        (0, -11_644_473_600, 0),
        (1, -11_644_473_600, 100),
        (116_444_736_000_000_000, 0, 0),
        (116_444_735_999_999_999, -1, 999_999_900),
        (133_485_408_001_234_567, 1_704_067_200, 123_456_700),
        // 1960-01-01T00:00:00.5Z
        (113_288_544_005_000_000, -315_619_200, 500_000_000),
        (.max, 1_833_029_933_770, 955_161_500),
    ] as [(UInt64, Int64, UInt64)])
    func fileTime(rawValue: UInt64, seconds: Int64, nanoseconds: UInt64) {
        let time = Bridge.FileTime(rawValue: rawValue)
        #expect(time.seconds == seconds)
        #expect(time.nanoseconds == nanoseconds)
        #expect(SMBStat.Timestamp(time) == SMBStat.Timestamp(seconds: seconds, nanoseconds: nanoseconds))
    }

    @Test("a date becomes the nearest file time") func dates() {
        #expect(Bridge.FileTime(Date(timeIntervalSince1970: 0))?.rawValue == 116_444_736_000_000_000)
        #expect(Bridge.FileTime(Date(timeIntervalSince1970: -0.5))?.rawValue == 116_444_735_995_000_000)
        #expect(Bridge.FileTime(Date(timeIntervalSince1970: -11_644_473_599))?.rawValue == 10_000_000)
        // A microsecond is not lost to the way a `Date` rounds.
        for microseconds in stride(from: 0, to: 1_000_000, by: 7919) {
            let date = Date(timeIntervalSinceReferenceDate: 725_760_000 + Double(microseconds) / 1_000_000)
            let time = Bridge.FileTime(date)
            #expect(time.map { ($0.nanoseconds + 500) / 1000 } == UInt64(microseconds))
        }
    }

    @Test("a date that servers cannot keep is refused", arguments: [
        .nan,
        .infinity,
        -.infinity,
        .greatestFiniteMagnitude,
        -.greatestFiniteMagnitude,
        // The start of 1601, which as a file time sets no time, the year 1600, and the year 30900.
        -11_644_473_600,
        -11_676_096_000,
        912_000_000_000,
    ] as [Double])
    func impossibleDates(interval: Double) {
        #expect(Bridge.FileTime(Date(timeIntervalSince1970: interval)) == nil)
        let error = #expect(throws: SMBError.self) {
            try Bridge.basicInformation(
                dates: [nil, Date(timeIntervalSince1970: interval), nil, nil],
                fileAttributes: nil,
                operation: "test"
            )
        }
        #expect(error?.posixCode == POSIXErrorCode.EINVAL.rawValue)
    }

    @Test("what is not set is sent as such") func basicInformation() throws {
        let information = try Bridge.basicInformation(
            dates: [Date(timeIntervalSince1970: 0), nil, Date(timeIntervalSince1970: 1), nil],
            fileAttributes: .hidden,
            operation: "test"
        )
        var expected = Data()
        expected.appendLittleEndian(UInt64(116_444_736_000_000_000))
        expected.appendLittleEndian(UInt64.max)
        expected.appendLittleEndian(UInt64(116_444_736_010_000_000))
        expected.appendLittleEndian(UInt64.max)
        expected.appendLittleEndian(UInt32(2))
        expected.appendLittleEndian(UInt32(0))
        #expect(information == expected)
        let nothing = try Bridge.basicInformation(dates: [nil, nil, nil, nil], fileAttributes: nil, operation: "test")
        #expect(nothing == Data(repeating: 0xFF, count: 32) + Data(count: 8))
    }

    // MARK: Types

    @Test("the attributes tell files from directories") func plainTypes() {
        #expect(Bridge.NodeType(attributes: [], reparseTag: 0) == .file)
        #expect(Bridge.NodeType(attributes: .archive, reparseTag: 0xA000_000C) == .file)
        #expect(Bridge.NodeType(attributes: [.directory, .hidden], reparseTag: 0) == .directory)
    }

    @Test("the tag of a reparse point tells whether it stands for something else", arguments: [
        (0, .link), // Not reported
        (0xA000_000C, .link), // IO_REPARSE_TAG_SYMLINK
        (0xA000_0003, .link), // IO_REPARSE_TAG_MOUNT_POINT
        (0xA000_001D, .link), // IO_REPARSE_TAG_LX_SYMLINK
        (0x8000_0023, .socket), // IO_REPARSE_TAG_AF_UNIX
        (0x8000_0024, .fifo), // IO_REPARSE_TAG_LX_FIFO
        (0x8000_0025, .characterDevice), // IO_REPARSE_TAG_LX_CHR
        (0x8000_0026, .blockDevice), // IO_REPARSE_TAG_LX_BLK
        (0x2000_0001, .link), // A name surrogate without a name of its own here
        (0x8000_0013, .file), // IO_REPARSE_TAG_DEDUP
        (0x9000_001A, .file), // IO_REPARSE_TAG_CLOUD
    ] as [(UInt32, Bridge.NodeType)])
    func reparsePoints(tag: UInt32, type: Bridge.NodeType) {
        #expect(Bridge.NodeType(attributes: .reparsePoint, reparseTag: tag) == type)
        let directory = Bridge.NodeType(attributes: [.reparsePoint, .directory], reparseTag: tag)
        #expect(directory == (type == .file ? .directory : type))
    }

    // MARK: FileAllInformation

    @Test("everything about an item but its tag comes in one reply") func allInformation() throws {
        var data = Data()
        for value in [10, 20, 30, 40] as [UInt64] {
            data.appendLittleEndian(value)
        }
        data.appendLittleEndian(UInt32(0x20)) // Attributes
        data.appendLittleEndian(UInt32(0))
        data.appendLittleEndian(UInt64(4096)) // Allocation size
        data.appendLittleEndian(UInt64(1 << 40)) // End of file
        data.appendLittleEndian(UInt32(3)) // Links
        data.appendLittleEndian(UInt32(0))
        data.appendLittleEndian(UInt64(77)) // File ID
        // The rest may be cut.
        let stat = try data.withUnsafeBytes { try Bridge.Stat(allInformation: .init($0, operation: "test")) }
        #expect(stat == Bridge.Stat(
            attributes: .archive,
            linkCount: 3,
            inode: 77,
            size: 1 << 40,
            creationTime: Bridge.FileTime(rawValue: 10),
            accessTime: Bridge.FileTime(rawValue: 20),
            modificationTime: Bridge.FileTime(rawValue: 30),
            changeTime: Bridge.FileTime(rawValue: 40)
        ))
        for count in stride(from: 0, to: data.count, by: 7) {
            let error = #expect(throws: SMBError.self) {
                try data.prefix(count).withUnsafeBytes { try Bridge.Stat(allInformation: .init($0, operation: "test")) }
            }
            #expect(error?.ntStatus == .invalidNetworkResponse)
        }
    }

    // MARK: Directory entries

    /// Encodes entries as a server does, each aligned to 8 bytes.
    private static func page(_ entries: [(name: String, attributes: UInt32, extendedAttributeSize: UInt32)])
    -> [UInt8] {
        var page = Data()
        for (index, entry) in entries.enumerated() {
            let name = entry.name.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
            let length = (80 + name.count + 7) & ~7
            let isLast = index == entries.count - 1
            page.appendLittleEndian(UInt32(isLast ? 0 : length))
            page.appendLittleEndian(UInt32(0)) // File index
            for value in [10, 20, 30, 40, 500, 4096] as [UInt64] {
                page.appendLittleEndian(value)
            }
            page.appendLittleEndian(entry.attributes)
            page.appendLittleEndian(UInt32(name.count))
            page.appendLittleEndian(entry.extendedAttributeSize)
            page.appendLittleEndian(UInt32(0))
            page.appendLittleEndian(UInt64(index + 1))
            page.append(contentsOf: name)
            page.append(Data(count: isLast ? 0 : length - 80 - name.count))
        }
        return Array(page)
    }

    private static func decode(_ page: [UInt8]) throws -> [Bridge.DirectoryEntry] {
        try page.withUnsafeBytes { try Bridge.DirectoryEntry.decode(Bridge.ReplyReader($0, operation: "test")) }
    }

    @Test("a page has an entry after another") func entries() throws {
        let entries = try Self.decode(Self.page([
            ("a", 0x20, 99),
            ("Fotografias 📷", 0x10, 0),
            ("link", 0x400, 0xA000_000C),
        ]))
        #expect(entries.map(\.name) == ["a", "Fotografias 📷", "link"])
        #expect(entries.map(\.stat.type) == [.file, .directory, .link])
        #expect(entries.map(\.stat.reparseTag) == [0, 0, 0xA000_000C])
        #expect(entries.map(\.stat.inode) == [1, 2, 3])
        #expect(entries[0].stat == Bridge.Stat(
            attributes: .archive,
            inode: 1,
            size: 500,
            creationTime: Bridge.FileTime(rawValue: 10),
            accessTime: Bridge.FileTime(rawValue: 20),
            modificationTime: Bridge.FileTime(rawValue: 30),
            changeTime: Bridge.FileTime(rawValue: 40)
        ))
        #expect(try Self.decode([]).isEmpty)
    }

    @Test("a page that does not hold together is an error") func malformedPages() {
        let page = Self.page([("a", 0, 0), ("b", 0, 0)])
        var overlapping = page
        overlapping[0] = 79
        var distant = page
        distant[3] = 0xFF
        for page in [Array(page.dropLast()), Array(page.prefix(79)), overlapping, distant] {
            let error = #expect(throws: SMBError.self) { try Self.decode(page) }
            #expect(error?.ntStatus == .invalidNetworkResponse)
        }
    }

    @Test("a name that is not that of an entry of the directory is an error", arguments: [
        "",
        "/",
        "\\",
        "./",
        "../",
        "../victim",
        #"..\victim"#,
        "a/b",
        #"a\b"#,
        "/a",
        "a\0",
        "\0",
        // The separator and the combining mark are one `Character`.
        "../\u{301}x",
        "..\\\u{301}x",
    ])
    func escapingNames(name: String) {
        let page = Self.page([("a", 0, 0), (name, 0x10, 0), ("b", 0, 0)])
        let error = #expect(throws: SMBError.self) { try Self.decode(page) }
        #expect(error?.ntStatus == .invalidNetworkResponse)
    }

    @Test("names with dots, and those of the directory and its parent, are kept") func dottedNames() throws {
        let names = [".", "..", "...", ".hidden", "a..b", "\u{301}x"]
        #expect(try Self.decode(Self.page(names.map { ($0, 0x10, 0) })).map(\.name) == names)
    }

    @Test("a malformed page is an error also when it was asked for together with a good one")
    func malformedSecondPage() throws {
        typealias Answer = Bridge.Compound.Answer<Bridge.DirectoryPage>
        let entries = try Self.decode(Self.page([("a", 0, 0)]))
        let good = Answer(operation: "test", result: .success(.entries(entries)))

        let malformed = Answer(operation: "test", result: Result {
            try .entries(Self.decode(Self.page([("../victim", 0x10, 0)])))
        })
        let directory = Bridge.DirectoryHandle(fileID: .allOnes)
        let error = #expect(throws: SMBError.self) { try directory.receive([good, malformed]) }
        #expect(error?.ntStatus == .invalidNetworkResponse)

        // Any other failure may be for asking for two pages at once: the next request tells.
        let refused = Answer(
            operation: "test",
            result: .failure(SMBError.fromStatus(.invalidParameter, operation: "test"))
        )
        let other = Bridge.DirectoryHandle(fileID: .allOnes)
        try other.receive([good, refused])
        #expect(try other.withState { $0.entries } == entries)
        #expect(try !other.withState { $0.isAtEnd })
    }

    @Test("no page a server can send makes the client read past it") func corruptedPages() {
        var generator = SystemRandomNumberGenerator()
        let page = Self.page([("a", 0, 0), ("Fotografias", 0x10, 0), ("link", 0x400, 0xA000_000C)])
        for _ in 0 ..< 5000 {
            var page = page
            for _ in 0 ..< Int.random(in: 1 ... 6, using: &generator) {
                page[Int.random(in: page.indices, using: &generator)] = .random(in: 0 ... 255, using: &generator)
            }
            _ = try? Self.decode(page)
        }
    }
}
