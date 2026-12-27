@testable import SwiftSMB
import Foundation
import Testing

/// Every field of a reply comes from the server, so nothing in it may make the client read past its end.
struct ReplyReaderTests {
    private static func read<Value>(_ bytes: [UInt8], _ body: (Bridge.ReplyReader) throws -> Value) rethrows -> Value {
        try bytes.withUnsafeBytes { try body(Bridge.ReplyReader($0, operation: "test")) }
    }

    @Test("integers are little-endian, at any offset") func integers() throws {
        let bytes: [UInt8] = [0xFF, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08]
        try Self.read(bytes) { reply throws in
            #expect(try reply.integer(at: 0, as: UInt8.self) == 0xFF)
            #expect(try reply.integer(at: 1, as: UInt16.self) == 0x0201)
            #expect(try reply.integer(at: 1, as: UInt32.self) == 0x0403_0201)
            #expect(try reply.integer(at: 1, as: UInt64.self) == 0x0807_0605_0403_0201)
            #expect(try reply.length(at: 1) == 0x0403_0201)
        }
    }

    @Test("strings and paths are UTF-16") func strings() throws {
        let bytes = Array("Ação\\ficheiro.txt".utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
        try Self.read(bytes) { reply throws in
            #expect(try reply.string(at: 0, byteCount: 8) == "Ação")
            #expect(try reply.path(at: 0, byteCount: bytes.count) == "Ação/ficheiro.txt")
            #expect(try reply.string(at: bytes.count, byteCount: 0).isEmpty)
            // Half a code unit is no character.
            #expect(try reply.string(at: 0, byteCount: 3) == "A")
        }
    }

    @Test("a field past the end of the reply is an error, never a read", arguments: [
        (offset: 0, count: 5),
        (offset: 4, count: 1),
        (offset: 5, count: 0),
        (offset: -1, count: 1),
        (offset: 0, count: -1),
        (offset: Int.max, count: 1),
        (offset: 1, count: Int.max),
    ])
    func outOfBounds(offset: Int, count: Int) {
        Self.read([1, 2, 3, 4]) { reply in
            let error = #expect(throws: SMBError.self) { try reply.bytes(at: offset, count: count) }
            #expect(error?.ntStatus == .invalidNetworkResponse)
            #expect(error?.operation == "test")
        }
    }

    @Test("an empty reply has no fields") func empty() {
        let reply = Bridge.ReplyReader(UnsafeRawBufferPointer(start: nil, count: 0), operation: "test")
        #expect(throws: SMBError.self) { try reply.integer(at: 0, as: UInt8.self) }
        #expect(throws: SMBError.self) { try reply.length(at: 0) }
    }

    @Test("appended integers are little-endian") func appending() {
        var data = Data()
        data.appendLittleEndian(UInt16(0x0201))
        data.appendLittleEndian(UInt32(0x0605_0403))
        data.appendLittleEndian(UInt8(0x07))
        #expect(data == Data([1, 2, 3, 4, 5, 6, 7]))
    }
}
