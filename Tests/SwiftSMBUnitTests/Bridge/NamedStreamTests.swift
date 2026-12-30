@testable import SwiftSMB
import Foundation
import Testing

/// The streams of an item as they travel (MS-FSCC 2.4.49), and the names they can have.
struct NamedStreamTests {
    private static func encode(_ streams: [(name: String, size: UInt64)]) -> [UInt8] {
        var data = Data()
        for (index, stream) in streams.enumerated() {
            let name = stream.name.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
            let length = (24 + name.count + 7) & ~7
            let isLast = index == streams.count - 1
            data.appendLittleEndian(UInt32(isLast ? 0 : length))
            data.appendLittleEndian(UInt32(name.count))
            data.appendLittleEndian(stream.size)
            data.appendLittleEndian(stream.size)
            data.append(contentsOf: name)
            data.append(Data(count: isLast ? 0 : length - 24 - name.count))
        }
        return Array(data)
    }

    private static func decode(_ bytes: [UInt8]) throws -> [Bridge.NamedStream] {
        try bytes.withUnsafeBytes { try Bridge.NamedStream.decode(Bridge.ReplyReader($0, operation: "test")) }
    }

    @Test("the contents of the file are left out") func contents() throws {
        #expect(try Self.decode(Self.encode([("::$DATA", 9)])).isEmpty)
        // A directory has no contents, and Windows then answers with nothing.
        #expect(try Self.decode([]).isEmpty)
    }

    @Test("names come without the type of the stream") func names() throws {
        let streams = try Self.decode(Self.encode([
            ("::$DATA", 9),
            (":Zone.Identifier:$DATA", 26),
            (":Notas 📷:$DATA", 1 << 40),
            // A combining mark forms one `Character` with the separator before it.
            (":\u{301}a:$DATA", 1),
        ]))
        #expect(streams == [
            Bridge.NamedStream(name: "Zone.Identifier", size: 26),
            Bridge.NamedStream(name: "Notas 📷", size: 1 << 40),
            Bridge.NamedStream(name: "\u{301}a", size: 1),
        ])
    }

    @Test("a reply that does not hold together is an error") func malformed() {
        let bytes = Self.encode([(":a:$DATA", 1), (":b:$DATA", 2)])
        for bytes in [
            Array(bytes.prefix(20)),
            Array(bytes.prefix(30)),
            Array(bytes.dropLast()),
            Self.encode([("a", 1)]),
        ] {
            let error = #expect(throws: SMBError.self) { try Self.decode(bytes) }
            #expect(error?.ntStatus == .invalidNetworkResponse)
        }
    }

    @Test("a stream can have any name that leaves its file's alone") func validation() throws {
        for name in ["a", "Zone.Identifier", "com.apple.metadata", "what? <this>*", String(
            repeating: "a",
            count: 255
        )] {
            try SMBPathValidation.validateStreamName(name, operation: "test")
        }
        for name in ["", "a:b", "a/b", "a\\b", "a\0", String(repeating: "a", count: 256)] {
            #expect(throws: SMBError.invalidArgument(.invalidStreamName(name), operation: "test")) {
                try SMBPathValidation.validateStreamName(name, operation: "test")
            }
        }
    }
}
