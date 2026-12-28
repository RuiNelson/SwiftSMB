@testable import SwiftSMB
import Foundation
import Testing

/// The contexts of an open and of its answer (MS-SMB2 2.2.13.2 and 2.2.14.2).
struct CreateContextTests {
    private typealias CreateContext = Bridge.CreateContext

    private static func decode(_ bytes: [UInt8]) throws -> [CreateContext] {
        try bytes.withUnsafeBytes { try CreateContext.decode(Bridge.ReplyReader($0, operation: "test")) }
    }

    @Test("a context without data has a name only") func withoutData() {
        #expect(Array(CreateContext.encode([CreateContext(name: .maximalAccess)])) == [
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
            0,
            0,
            0,
            0,
            0,
            0,
        ] + Array("MxAc".utf8) + [0, 0, 0, 0])
    }

    @Test("contexts are chained, each aligned to 8 bytes") func chain() throws {
        let contexts = [
            CreateContext(name: .maximalAccess, data: Data([1, 2, 3])),
            CreateContext(name: .maximalAccess, data: Data([4, 5, 6, 7, 8])),
        ]
        let encoded = Array(CreateContext.encode(contexts))
        // The offset of the next one, where the name is, where the data is, and how long it is.
        #expect(Array(encoded[..<16]) == [32, 0, 0, 0, 16, 0, 4, 0, 0, 0, 24, 0, 3, 0, 0, 0])
        #expect(Array(encoded[32 ..< 48]) == [0, 0, 0, 0, 16, 0, 4, 0, 0, 0, 24, 0, 5, 0, 0, 0])
        #expect(encoded.count == 32 + 24 + 5)
        #expect(try Self.decode(encoded) == contexts)
    }

    @Test("no contexts are no bytes") func empty() throws {
        #expect(CreateContext.encode([]).isEmpty)
        #expect(try Self.decode([]).isEmpty)
    }

    @Test("contexts SwiftSMB does not know are left out") func unknown() throws {
        var bytes = Array(CreateContext.encode([
            CreateContext(name: .maximalAccess, data: Data([1])),
            CreateContext(name: .maximalAccess, data: Data([2])),
        ]))
        bytes.replaceSubrange(16 ..< 20, with: Array("QFid".utf8))
        #expect(try Self.decode(bytes) == [CreateContext(name: .maximalAccess, data: Data([2]))])
    }

    @Test("the rights of the user come with a status of their own") func maximalAccess() throws {
        func rights(_ data: [UInt8]) throws -> Bridge.AccessRights {
            try Bridge.AccessRights(maximalAccessIn: Bridge.OpenReply(fileID: .allOnes, contexts: [
                CreateContext(name: .maximalAccess, data: Data(data)),
            ]))
        }
        #expect(try rights([0, 0, 0, 0, 0x89, 0, 0x12, 0]).rawValue == 0x0012_0089)
        // STATUS_NONE_MAPPED
        let refused = #expect(throws: SMBError.self) { try rights([0x73, 0, 0, 0xC0, 0, 0, 0, 0]) }
        #expect(refused?.ntStatus?.rawValue == 0xC000_0073)
        let cut = #expect(throws: SMBError.self) { try rights([0, 0, 0, 0, 1]) }
        #expect(cut?.ntStatus == .invalidNetworkResponse)
        let missing = #expect(throws: SMBError.self) {
            try Bridge.AccessRights(maximalAccessIn: Bridge.OpenReply(fileID: .allOnes, contexts: []))
        }
        #expect(missing?.ntStatus == .notSupported)
    }

    @Test("no contexts a server can send make the client read past them, or read forever") func corrupted() {
        var generator = SystemRandomNumberGenerator()
        let bytes = Array(CreateContext.encode([
            CreateContext(name: .maximalAccess, data: Data([1, 2, 3, 4, 5, 6, 7, 8])),
            CreateContext(name: .maximalAccess, data: Data([1, 2, 3, 4, 5, 6, 7, 8])),
        ]))
        for _ in 0 ..< 5000 {
            var bytes = bytes
            for _ in 0 ..< Int.random(in: 1 ... 6, using: &generator) {
                bytes[Int.random(in: bytes.indices, using: &generator)] = .random(in: 0 ... 255, using: &generator)
            }
            _ = try? Self.decode(bytes)
        }
    }
}
