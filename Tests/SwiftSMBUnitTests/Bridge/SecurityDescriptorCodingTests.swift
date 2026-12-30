@testable import SwiftSMB
import Foundation
import Testing

/// Security descriptors as they travel (MS-DTYP 2.4.6), and what ``SMBSecurityDescriptor`` makes of them.
struct SecurityDescriptorCodingTests {
    private static let everyone: [UInt8] = [1, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0]
    private static let administrators: [UInt8] = [1, 2, 0, 0, 0, 0, 0, 5, 0x20, 0, 0, 0, 0x20, 0x02, 0, 0]

    /// A descriptor with an owner and a list of `entries`, whose control flags are `control`.
    private static func descriptor(control: UInt16 = 0x8004, revision: UInt8 = 2, entries: [[UInt8]]) -> [UInt8] {
        let listLength = 8 + entries.reduce(0) { $0 + $1.count }
        return [1, 0, UInt8(control & 0xFF), UInt8(control >> 8)]
            + [20, 0, 0, 0] + [0, 0, 0, 0] + [0, 0, 0, 0] + [36, 0, 0, 0]
            + administrators
            + [revision, 0, UInt8(listLength & 0xFF), UInt8(listLength >> 8), UInt8(entries.count), 0, 0, 0]
            + entries.flatMap(\.self)
    }

    private static func entry(kind: UInt8, flags: UInt8 = 0, body: [UInt8]) -> [UInt8] {
        [kind, flags, UInt8(4 + body.count), 0] + body
    }

    private static func decode(_ bytes: [UInt8]) throws -> SMBSecurityDescriptor {
        try bytes.withUnsafeBytes { buffer in
            try SMBSecurityDescriptor(Bridge.SecurityDescriptor(Bridge.ReplyReader(buffer, operation: "test")))
        }
    }

    @Test("a descriptor is encoded as Windows does, and decoded back") func basicEntry() throws {
        let bytes = Self.descriptor(entries: [Self.entry(kind: 0, body: [0xFF, 0x01, 0x1F, 0] + Self.everyone)])
        let descriptor = SMBSecurityDescriptor(
            owner: SMBSecurityDescriptor.SID("S-1-5-32-544"),
            discretionaryAccessControlList: SMBSecurityDescriptor.AccessControlList(entries: [
                SMBSecurityDescriptor.AccessControlEntry(
                    kind: .allowed,
                    accessMask: SMBSecurityDescriptor.AccessMask(rawValue: 0x001F_01FF),
                    trustee: .everyone
                ),
            ])
        )
        #expect(Array(descriptor.bridgeValue.encoded()) == bytes)
        #expect(try Self.decode(bytes) == descriptor)
    }

    @Test("a 48-bit authority is big-endian") func authority() throws {
        let sid = SMBSecurityDescriptor.SID(identifierAuthority: 0x0102_0304_0506, subauthorities: [])
        let encoded = SMBSecurityDescriptor(owner: sid).bridgeValue.encoded()
        #expect(Array(encoded.suffix(8)) == [1, 0, 1, 2, 3, 4, 5, 6])
        #expect(try Self.decode(Array(encoded)).owner == sid)
    }

    @Test("the flags that say how a list inherits survive", arguments: [
        (isProtected: false, isAutoInherited: false, control: UInt16(0x8004)),
        (isProtected: true, isAutoInherited: false, control: 0x9004),
        (isProtected: false, isAutoInherited: true, control: 0x8504),
        (isProtected: true, isAutoInherited: true, control: 0x9504),
    ])
    func inheritance(isProtected: Bool, isAutoInherited: Bool, control: UInt16) throws {
        let list = SMBSecurityDescriptor.AccessControlList(
            entries: [],
            isProtected: isProtected,
            isAutoInherited: isAutoInherited
        )
        let encoded = Array(SMBSecurityDescriptor(discretionaryAccessControlList: list).bridgeValue.encoded())
        #expect(UInt16(encoded[2]) | UInt16(encoded[3]) << 8 == control)
        #expect(try Self.decode(encoded).discretionaryAccessControlList == list)
    }

    @Test("a missing list and an empty one are different") func missingAndEmptyLists() throws {
        #expect(try Self.decode([1, 0, 4, 0x80] + [UInt8](repeating: 0, count: 16))
            .discretionaryAccessControlList == nil)
        #expect(try Self.decode(Self.descriptor(entries: [])).discretionaryAccessControlList?.entries.isEmpty == true)
    }

    /// Entries that say more than a mask and a trustee: reading a list and sending it back must not lose it.
    @Test("entries of every kind are sent back as they were read", arguments: [
        // Conditional: "artx" and the condition follow the trustee.
        entry(kind: 0x09, body: [1, 0, 0, 0] + everyone + Array("artx".utf8) + [0xF8, 1, 2, 3]),
        entry(kind: 0x0A, flags: 0x10, body: [1, 0, 0, 0] + everyone + Array("artx".utf8)),
        // About the objects of a directory service, with both, one, and none of their object types.
        entry(kind: 0x05, body: [1, 0, 0, 0] + [3, 0, 0, 0] + [UInt8](1 ... 32) + everyone),
        entry(kind: 0x06, body: [1, 0, 0, 0] + [2, 0, 0, 0] + [UInt8](1 ... 16) + everyone),
        entry(kind: 0x0B, body: [1, 0, 0, 0] + [0, 0, 0, 0] + everyone + Array("artx".utf8)),
        // A kind from the future.
        entry(kind: 0x7F, body: [1, 0, 0, 0] + everyone + [9, 9, 9, 9]),
    ])
    func unusualEntries(entry: [UInt8]) throws {
        let bytes = Self.descriptor(
            revision: 4,
            entries: [entry, Self.entry(kind: 1, body: [2, 0, 0, 0] + Self.everyone)]
        )
        let descriptor = try Self.decode(bytes)
        let entries = try #require(descriptor.discretionaryAccessControlList?.entries)
        #expect(entries.map(\.kind.rawValue) == [entry[0], 1])
        #expect(entries.map(\.trustee) == [.everyone, .everyone])
        #expect(Array(descriptor.bridgeValue.encoded()) == bytes)
    }

    @Test("application data is padded to the alignment entries need") func applicationDataPadding() throws {
        let entry = SMBSecurityDescriptor.AccessControlEntry(
            kind: .conditionallyAllowed,
            accessMask: .readData,
            trustee: .everyone,
            applicationData: Data([1, 2, 3, 4, 5])
        )
        let list = SMBSecurityDescriptor.AccessControlList(entries: [entry, entry])
        let encoded = Array(SMBSecurityDescriptor(discretionaryAccessControlList: list).bridgeValue.encoded())
        let decoded = try #require(Self.decode(encoded).discretionaryAccessControlList)
        #expect(decoded.entries.map { Array($0.applicationData) } == [
            [1, 2, 3, 4, 5, 0, 0, 0],
            [1, 2, 3, 4, 5, 0, 0, 0],
        ])
    }

    @Test("a descriptor that was cut is an error") func incomplete() {
        let bytes = Self.descriptor(entries: [Self.entry(kind: 0, body: [0xFF, 0x01, 0x1F, 0] + Self.everyone)])
        for count in 0 ..< bytes.count {
            let error = #expect(throws: SMBError.self) { try Self.decode(Array(bytes.prefix(count))) }
            #expect(error?.ntStatus == .invalidNetworkResponse)
        }
    }

    @Test("no descriptor a server can send makes the client read past it") func corrupted() {
        var generator = SystemRandomNumberGenerator()
        let bytes = Self.descriptor(entries: [
            Self.entry(kind: 0x09, body: [1, 0, 0, 0] + Self.everyone + Array("artx".utf8)),
            Self.entry(kind: 0x05, body: [1, 0, 0, 0] + [3, 0, 0, 0] + [UInt8](1 ... 32) + Self.everyone),
        ])
        for _ in 0 ..< 5000 {
            var bytes = bytes
            for _ in 0 ..< Int.random(in: 1 ... 6, using: &generator) {
                bytes[Int.random(in: bytes.indices, using: &generator)] = .random(in: 0 ... 255, using: &generator)
            }
            _ = try? Self.decode(bytes)
        }
    }
}
