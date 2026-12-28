@testable import SwiftSMB
import Foundation
import Testing

/// What an open asks the server for (MS-SMB2 2.2.13).
struct OpenRequestTests {
    private static func request(
        _ accessMode: Bridge.OpenAccessMode,
        _ options: Bridge.OpenOptions = []
    ) -> Bridge.OpenRequest {
        Bridge.OpenRequest(path: "a", flags: Bridge.OpenFlags(accessMode, options: options), sharing: [.read])
    }

    @Test("the access mode decides the rights asked for") func access() {
        // FILE_READ_DATA | FILE_READ_EA | FILE_READ_ATTRIBUTES, and the same for writing.
        #expect(Self.request(.readOnly).access.rawValue == 0x89)
        #expect(Self.request(.writeOnly).access.rawValue == 0x112)
        #expect(Self.request(.readWrite).access.rawValue == 0x19B)
    }

    @Test("the options decide what happens if the file exists or does not", arguments: [
        ([], 1), // FILE_OPEN
        (.create, 3), // FILE_OPEN_IF
        (.truncate, 4), // FILE_OVERWRITE
        ([.create, .truncate], 5), // FILE_OVERWRITE_IF
        ([.create, .exclusive], 2), // FILE_CREATE
        ([.create, .exclusive, .truncate], 2),
        // Without `create`, `exclusive` has nothing to say.
        (.exclusive, 1),
        ([.exclusive, .truncate], 4),
    ] as [(Bridge.OpenOptions, UInt32)])
    func disposition(options: Bridge.OpenOptions, expected: UInt32) {
        #expect(Self.request(.readWrite, options).disposition.rawValue == expected)
    }

    @Test("a directory is opened only when asked for") func directory() {
        // FILE_NON_DIRECTORY_FILE and FILE_DIRECTORY_FILE
        #expect(Self.request(.readOnly).options.rawValue == 0x40)
        #expect(Self.request(.readOnly, .directory).options.rawValue == 0x01)
    }

    @Test("a synchronous file is written through the server's cache") func synchronous() {
        let request = Self.request(.writeOnly, .synchronous)
        // SYNCHRONIZE and FILE_NO_INTERMEDIATE_BUFFERING
        #expect(request.access.rawValue == 0x0010_0112)
        #expect(request.options.rawValue == 0x48)
    }

    @Test("appending is up to the client") func append() {
        #expect(Self.request(.writeOnly, .append) == Self.request(.writeOnly))
    }

    @Test("a lease is asked for with its key and state") func lease() throws {
        let key = try #require(Bridge.LeaseKey(Data(1 ... 16)))
        let context = Bridge.CreateContext.lease([.readCaching, .handleCaching], key: key)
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
            32,
            0,
            0,
            0,
        ] + Array("RqLs".utf8) + [0, 0, 0, 0] + Array(1 ... 16) + [3, 0, 0, 0] + [UInt8](repeating: 0, count: 12))
    }

    @Test("public sharing modes are the server's") func sharing() {
        #expect(SMBFile.Sharing.read.bridgeValue == .read)
        #expect(SMBFile.Sharing.write.bridgeValue == .write)
        #expect(SMBFile.Sharing.delete.bridgeValue == .delete)
        #expect(SMBFile.Sharing([.read, .write, .delete]).bridgeValue == .all)
    }
}
