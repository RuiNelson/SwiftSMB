@testable import SwiftSMB
import Foundation
import Testing

/// Links that the server leaves to the client to follow (MS-SMB2 2.2.2.2.1).
struct LinkOnPathTests {
    private typealias LinkOnPath = Bridge.LinkOnPath

    private static func decode(_ bytes: [UInt8], isInErrorContext: Bool) throws -> LinkOnPath {
        try bytes.withUnsafeBytes { buffer in
            try LinkOnPath(Bridge.ReplyReader(buffer, operation: "test"), isInErrorContext: isInErrorContext)
        }
    }

    /// What Samba 4.25 answers to an open of `probe-link-dir/x.txt`, where `probe-link-dir` leads to `Reports`.
    private static let answer: [UInt8] = [
        0x38,
        0,
        0,
        0,
        0,
        0,
        0,
        0, // The error context
        0x34,
        0,
        0,
        0,
        0x53,
        0x59,
        0x4D,
        0x4C,
        0x0C,
        0,
        0,
        0xA0,
        0x28,
        0,
        0x0C,
        0,
        0,
        0,
        0x0E,
        0,
        0x0E,
        0,
        0x0E,
        0,
        0x01,
        0,
        0,
        0,
    ] + [UInt8](Array("ReportsReports".utf8).flatMap { [$0, 0] })

    @Test("the server says where the link leads, and what it has not looked at") func decoding() throws {
        let link = try Self.decode(Self.answer, isInErrorContext: true)
        #expect(link == LinkOnPath(target: "Reports", isAbsolute: false, unresolvedLength: 6))
        #expect(link.resolve("probe-link-dir/x.txt") == "Reports/x.txt")
        // Before SMB 3.1.1 there is no error context.
        #expect(try Self.decode(Array(Self.answer.dropFirst(8)), isInErrorContext: false) == link)
    }

    @Test("an answer that is cut, or about something else, is an error") func malformed() {
        for count in 0 ..< Self.answer.count - 14 {
            let error = #expect(throws: SMBError.self) {
                try Self.decode(Array(Self.answer.prefix(count)), isInErrorContext: true)
            }
            #expect(error?.ntStatus == .invalidNetworkResponse)
        }
        for offset in [12, 16] {
            var bytes = Self.answer
            bytes[offset] ^= 1
            #expect(throws: SMBError.self) { try Self.decode(bytes, isInErrorContext: true) }
        }
    }

    @Test("the target takes the place of the link", arguments: [
        ("link", "target", 0, "target"),
        ("a/link", "target", 0, "a/target"),
        ("a/link/b/c", "target", 4, "a/target/b/c"),
        ("a/link", "../target", 0, "target"),
        ("a/b/link/c", "../../d/./target", 2, "d/target/c"),
        ("a/link", "..", 0, ""),
        // UTF-16 code units, not characters.
        ("a/link/📷", "Água", 3, "a/Água/📷"),
        // A combining mark forms one `Character` with the separator before it.
        ("a/link/\u{301}b", "../\u{301}c", 3, "\u{301}c/\u{301}b"),
    ])
    func resolving(path: String, target: String, unresolvedLength: Int, expected: String) {
        let link = LinkOnPath(target: target, isAbsolute: false, unresolvedLength: unresolvedLength)
        #expect(link.resolve(path) == expected)
    }

    @Test("a stream stays the target's, whether the server counts it or not", arguments: [0, 5])
    func stream(unresolvedLength: Int) {
        let link = LinkOnPath(target: "target", isAbsolute: false, unresolvedLength: unresolvedLength)
        #expect(link.resolve("a/link:name") == "a/target:name")
    }

    @Test("a link that leads out of the share is not followed", arguments: [
        LinkOnPath(target: "../../target", isAbsolute: false, unresolvedLength: 0),
        LinkOnPath(target: "/??/C:/target", isAbsolute: true, unresolvedLength: 0),
        // More than the path has.
        LinkOnPath(target: "target", isAbsolute: false, unresolvedLength: 100),
    ])
    private func outside(link: LinkOnPath) {
        #expect(link.resolve("a/link") == nil)
    }
}
