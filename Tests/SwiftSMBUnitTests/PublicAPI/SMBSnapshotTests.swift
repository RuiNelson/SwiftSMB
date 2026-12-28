@testable import SwiftSMB
import Foundation
import Testing

struct SMBSnapshotTests {
    @Test("the name of a snapshot says when it was taken, in UTC") func parsing() throws {
        let snapshot = try #require(SMBSnapshot("@GMT-2026.01.02-03.04.05"))
        #expect(snapshot.date == Date(timeIntervalSince1970: 1_767_323_045))
        #expect(snapshot.description == "@GMT-2026.01.02-03.04.05")
        #expect(snapshot.fileTime.rawValue == 134_117_966_450_000_000)
        #expect(SMBSnapshot("@GMT-2024.02.29-23.59.59")?.date == Date(timeIntervalSince1970: 1_709_251_199))
    }

    @Test("other names are none", arguments: [
        "",
        "2026.01.02-03.04.05",
        "@GMT-2026.01.02",
        "@GMT-2026-01-02-03.04.05",
        "@gmt-2026.01.02-03.04.05",
        "@GMT-2026.01.02-03.04.05 ",
        "@GMT-2026.01.02-03.04.0٥",
        "@GMT-+026.01.02-03.04.05",
        // No such day, hour, or month.
        "@GMT-2026.02.30-03.04.05",
        "@GMT-2025.02.29-03.04.05",
        "@GMT-2026.01.02-24.04.05",
        "@GMT-2026.13.02-03.04.05",
        "@GMT-2026.00.02-03.04.05",
        "@GMT-2026.01.02-03.60.05",
        // Before what a server can name.
        "@GMT-1600.12.31-23.59.59",
        "@GMT-0000.01.01-00.00.00",
    ])
    func invalid(name: String) {
        #expect(SMBSnapshot(name) == nil)
    }

    @Test("snapshots are ordered by when they were taken") func order() throws {
        let names = ["@GMT-2026.06.07-08.09.10", "@GMT-2025.12.31-23.59.59", "@GMT-2026.01.02-03.04.05"]
        #expect(names.compactMap(SMBSnapshot.init).sorted(by: >).map(\.description) == [
            "@GMT-2026.06.07-08.09.10",
            "@GMT-2026.01.02-03.04.05",
            "@GMT-2025.12.31-23.59.59",
        ])
    }
}

/// The snapshots of a share as they travel (MS-SMB2 2.2.32.2), and how one is asked for.
struct SnapshotCodingTests {
    private static func reply(count: Int, returned: Int, names: [String], cut: Int = 0) -> Data {
        let text = names.map { $0 + "\0" }.joined() + "\0"
        var data = Data()
        data.appendLittleEndian(UInt32(count))
        data.appendLittleEndian(UInt32(returned))
        data.appendLittleEndian(UInt32(text.utf16.count * 2))
        for unit in returned == 0 ? [] : Array(text.utf16) {
            data.appendLittleEndian(unit)
        }
        return data.dropLast(cut)
    }

    private static func decode(_ data: Data) throws -> Bridge.SnapshotList {
        try data.withUnsafeBytes { try Bridge.SnapshotList(Bridge.ReplyReader($0, operation: "test")) }
    }

    @Test("names come one after another") func names() throws {
        let names = ["@GMT-2026.06.07-08.09.10", "@GMT-2026.01.02-03.04.05"]
        let list = try Self.decode(Self.reply(count: 2, returned: 2, names: names))
        #expect(list.names == names)
        #expect(list.count == 2)
        #expect(try Self.decode(Self.reply(count: 0, returned: 0, names: [])).names.isEmpty)
    }

    @Test("a reply without room for the names says how long they are") func withoutNames() throws {
        let list = try Self
            .decode(Self.reply(count: 1, returned: 0, names: ["@GMT-2026.06.07-08.09.10"]) + Data(count: 4))
        #expect(list.names.isEmpty)
        #expect(list.count == 1)
        #expect(list.namesLength == 52)
    }

    @Test("a reply that was cut is an error") func incomplete() {
        for cut in [1, 10, 52, 60] {
            let error = #expect(throws: SMBError.self) {
                try Self.decode(Self.reply(count: 1, returned: 1, names: ["@GMT-2026.06.07-08.09.10"], cut: cut))
            }
            #expect(error?.ntStatus == .invalidNetworkResponse)
        }
    }

    @Test("a snapshot is asked for by its time") func timeWarp() throws {
        let snapshot = try #require(SMBSnapshot("@GMT-2026.01.02-03.04.05"))
        let context = Bridge.CreateContext.timeWarp(snapshot.fileTime)
        #expect(Array(Bridge.CreateContext.encode([context])) == [
            0,
            0,
            0,
            0,
            16,
            0,
            4,
            0,
            0,
            0,
            24,
            0,
            8,
            0,
            0,
            0,
        ] + Array("TWrp".utf8) + [0, 0, 0, 0] + withUnsafeBytes(
            of: snapshot.fileTime.rawValue.littleEndian,
            Array.init
        ))
    }

    @Test("only opens that change nothing are for a snapshot") func readOnlyOpens() {
        func isReadOnly(_ mode: Bridge.OpenAccessMode, _ options: Bridge.OpenOptions = []) -> Bool {
            Bridge.OpenRequest(path: "a", flags: Bridge.OpenFlags(mode, options: options), sharing: []).isReadOnly
        }
        #expect(isReadOnly(.readOnly))
        #expect(isReadOnly(.readOnly, [.directory, .synchronous]))
        #expect(!isReadOnly(.writeOnly))
        #expect(!isReadOnly(.readWrite))
        #expect(!isReadOnly(.readOnly, .create))
        #expect(!isReadOnly(.readOnly, .truncate))
        #expect(!Bridge.OpenRequest(path: "a", access: .writeAttributes).isReadOnly)
        #expect(!Bridge.OpenRequest(path: "a", access: [.readControl, .writeDACL]).isReadOnly)
        #expect(Bridge.OpenRequest(path: "a", access: .readControl).isReadOnly)
    }
}

/// Where a link leads, as it travels (MS-FSCC 2.1.2).
struct LinkTargetTests {
    /// A symbolic link or, with another tag, a mount point, which has no flags.
    private static func reparsePoint(tag: UInt32, substituteName: String, printName: String) -> Data {
        let names = substituteName + printName
        var data = Data()
        data.appendLittleEndian(tag)
        data.appendLittleEndian(UInt16((tag == 0xA000_000C ? 12 : 8) + names.utf16.count * 2))
        data.appendLittleEndian(UInt16(0))
        data.appendLittleEndian(UInt16(0))
        data.appendLittleEndian(UInt16(substituteName.utf16.count * 2))
        data.appendLittleEndian(UInt16(substituteName.utf16.count * 2))
        data.appendLittleEndian(UInt16(printName.utf16.count * 2))
        if tag == 0xA000_000C {
            data.appendLittleEndian(UInt32(1))
        }
        for unit in names.utf16 {
            data.appendLittleEndian(unit)
        }
        return data
    }

    private static func decode(_ data: Data) throws -> String {
        try data.withUnsafeBytes { try Bridge.decodeLinkTarget(Bridge.ReplyReader($0, operation: "test")) }
    }

    @Test("a link has a name for people, or else one of the server's", arguments: [
        (0xA000_000C, "..\\Água", "..\\Água", "..\\Água"),
        (0xA000_000C, #"\??\C:\Data"#, #"C:\Data"#, #"C:\Data"#),
        (0xA000_000C, #"\??\C:\Data"#, "", #"C:\Data"#),
        (0xA000_0003, #"\??\C:\Data"#, "", #"C:\Data"#),
        (0xA000_0003, #"\??\Volume"#, "D:\\", "D:\\"),
    ] as [(UInt32, String, String, String)])
    func names(tag: UInt32, substituteName: String, printName: String, expected: String) throws {
        let data = Self.reparsePoint(tag: tag, substituteName: substituteName, printName: printName)
        #expect(try Self.decode(data) == expected)
        let error = #expect(throws: SMBError.self) { try Self.decode(data.dropLast()) }
        #expect(error?.ntStatus == .invalidNetworkResponse)
    }

    @Test("a link of WSL has its target in UTF-8") func wsl() throws {
        let target = "../Água 📷"
        var data = Data()
        data.appendLittleEndian(UInt32(0xA000_001D))
        data.appendLittleEndian(UInt16(4 + target.utf8.count))
        data.appendLittleEndian(UInt16(0))
        data.appendLittleEndian(UInt32(2))
        data.append(contentsOf: target.utf8)
        #expect(try Self.decode(data) == target)
    }

    @Test("a reparse point of another kind is no link") func otherTag() {
        var data = Data()
        data.appendLittleEndian(UInt32(0x8000_0013))
        data.append(Data(count: 20))
        let error = #expect(throws: SMBError.self) { try Self.decode(data) }
        #expect(error?.ntStatus == .notAReparsePoint)
    }
}
