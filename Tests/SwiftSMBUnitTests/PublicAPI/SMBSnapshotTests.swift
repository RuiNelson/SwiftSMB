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

/// A client that reads a snapshot refuses changes before it asks the server anything. These clients never connected, so
/// a request would fail with another error.
struct SnapshotRefusalTests {
    private static func makeClient() throws -> SMBClient {
        let snapshot = try #require(SMBSnapshot("@GMT-2026.01.02-03.04.05"))
        return try SMBClient(
            server: SMBLocation(host: "localhost"),
            share: "share",
            configuration: SMBConfiguration(),
            snapshot: snapshot,
            credentials: nil,
            context: Bridge.createContext(snapshot: snapshot.fileTime),
            negotiatedDialect: .smb3_11,
            serverGUID: UUID(),
            sessionID: 1,
            maxReadSize: 65536,
            maxWriteSize: 65536
        )
    }

    private static let changes: [(name: String, body: @Sendable (SMBClient, String) async throws -> Void)] = [
        ("openFile", { _ = try await $0.openFile([.read, .create], path: $1) }),
        ("dumpToFile", { try await $0.dumpToFile(Data(), path: $1, flags: .read) }),
        ("createDirectory", { try await $0.createDirectory(path: $1) }),
        ("createDirectory with its parents", { try await $0.createDirectory(path: $1, makePath: true) }),
        ("deleteFile", { try await $0.deleteFile(path: $1) }),
        ("deleteDirectory", { try await $0.deleteDirectory(path: $1) }),
        ("delete", { try await $0.delete(path: $1) }),
        ("rename", { try await $0.rename(from: "a", to: $1) }),
        ("truncateFile", { try await $0.truncateFile(path: $1, toSize: 0) }),
        ("createSymLink", { try await $0.createSymLink(path: $1, destination: "a") }),
        ("createHardLink", { try await $0.createHardLink(path: $1, existingPath: "a") }),
        ("changeDate", { try await $0.changeDate(path: $1) }),
        ("changeAttributes", { try await $0.changeAttributes(path: $1) { $0 } }),
        ("setSecurityDescriptor", {
            let list = SMBSecurityDescriptor.AccessControlList(entries: [])
            try await $0.setSecurityDescriptor(SMBSecurityDescriptor(discretionaryAccessControlList: list), path: $1)
        }),
        ("copyFile", { try await $0.copyFile(from: "a", to: $1) }),
        ("copyFile over a file", { try await $0.copyFile(from: "a", to: $1, overwrite: true) }),
        ("upload", {
            // Not even the local file is looked at.
            let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try await $0.upload(from: missing, to: $1) { _, _, _, _ in true }
        }),
        ("upload of a stream", {
            let stream = InputStream(data: Data("x".utf8))
            defer { #expect(stream.streamStatus == .notOpen) }
            try await $0.upload(from: stream, to: $1) { _, _, _, _ in true }
        }),
        ("watchDirectory", { _ = try await $0.watchDirectory(path: $1) }),
    ]

    @Test("a change is refused before anything is sent", arguments: changes.map(\.name))
    func refuses(name: String) async throws {
        let change = try #require(Self.changes.first { $0.name == name }).body
        // A request on such a client fails and closes it, which must not stop the tests.
        let error = await #expect(throws: (any Error).self) {
            try await SMBMisuseScope.$assertsOnMisuse.withValue(false) {
                try await change(Self.makeClient(), "dir/item")
            }
        }
        guard case .invalidArgument(.snapshotCannotChange, _) = error as? SMBError else {
            Issue.record("\(name) threw \(String(describing: error))")
            return
        }
    }

    @Test("a path that is no path is reported first", arguments: changes.map(\.name))
    func invalidPath(name: String) async throws {
        let change = try #require(Self.changes.first { $0.name == name }).body
        let error = await #expect(throws: SMBError.self) { try await change(Self.makeClient(), "../item") }
        guard case let .invalidArgument(reason, _) = error, reason != .snapshotCannotChange else {
            Issue.record("\(name) threw \(String(describing: error))")
            return
        }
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
        #expect(list.isComplete)
        #expect(try Self.decode(Self.reply(count: 0, returned: 0, names: [])).names.isEmpty)
    }

    @Test("a reply without room for the names says how long they are") func withoutNames() throws {
        let list = try Self
            .decode(Self.reply(count: 1, returned: 0, names: ["@GMT-2026.06.07-08.09.10"]) + Data(count: 4))
        #expect(list.names.isEmpty)
        #expect(list.count == 1)
        #expect(list.namesLength == 52)
        #expect(!list.isComplete)
    }

    @Test("a reply with some of the names says how long all of them are") func someNames() throws {
        let names = ["@GMT-2026.06.07-08.09.10", "@GMT-2026.01.02-03.04.05"]
        for cut in [0, 2, 52, 102] {
            let list = try Self.decode(Self.reply(count: 2, returned: 1, names: names, cut: cut))
            #expect(!list.isComplete)
            #expect(list.names.isEmpty)
            #expect(list.namesLength == 102)
        }
        // One that says it has them all, and does not.
        #expect(try !Self.decode(Self.reply(count: 3, returned: 3, names: names)).isComplete)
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
