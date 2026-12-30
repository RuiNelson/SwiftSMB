import Foundation
import SwiftSMB
import Testing

private typealias AccessControlEntry = SMBSecurityDescriptor.AccessControlEntry
private typealias AccessControlList = SMBSecurityDescriptor.AccessControlList

@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBSecurityTests {
    @Test("sets an Everyone full-control DACL")
    func setsEveryoneFullControlDACL() async throws {
        let connection = try await SMBClient(SMBLocation(host: testServerHost), share: TestShare.public)
        defer { try? await connection.close() }

        let path = uniquePath("security") + ".txt"
        let file = try await connection.openFile([.write, .create, .exclusive], path: path)
        try await file.close()
        defer { try? await connection.deleteFile(path: path) }

        let descriptor = SMBSecurityDescriptor(
            discretionaryAccessControlList: AccessControlList(entries: [
                AccessControlEntry(kind: .allowed, accessMask: .genericAll, trustee: .everyone),
            ])
        )
        try await connection.setSecurityDescriptor(descriptor, path: path)
    }

    /// Runs `body` with a new file on the share that keeps Windows access-control lists.
    private func withFile(_ body: (SMBClient, String) async throws -> Void) async throws {
        let connection = try await windowsShareConnection()
        defer { try? await connection.close() }
        let path = uniquePath("security") + ".txt"
        try await connection.dumpToFile(Data("text".utf8), path: path)
        defer { try? await connection.deleteFile(path: path) }
        try await body(connection, path)
    }

    @Test("reads the owner, the group and the list of files, directories and the share root")
    func readsDescriptors() async throws {
        let connection = try await windowsShareConnection()
        defer { try? await connection.close() }
        for path in ["report.txt", "Reports", ""] {
            let descriptor = try await connection.securityDescriptor(path: path)
            let owner = try #require(descriptor.owner)
            #expect(owner.description.hasPrefix("S-1-"))
            #expect(descriptor.group != nil)
            let list = try #require(descriptor.discretionaryAccessControlList)
            #expect(list.entries.contains { $0.kind == .allowed && !$0.accessMask.isEmpty })
        }
    }

    @Test("a list comes back as it was set")
    func roundTrip() async throws {
        try await withFile { connection, path in
            let owner = try await #require(connection.securityDescriptor(path: path).owner)
            let guests = try #require(SMBSecurityDescriptor.SID("S-1-5-32-546"))
            let list = AccessControlList(
                entries: [
                    AccessControlEntry(kind: .denied, accessMask: [.writeData, .appendData], trustee: guests),
                    AccessControlEntry(
                        kind: .allowed,
                        flags: .inherited,
                        accessMask: [.readData, .readAttributes, .readControl, .synchronize],
                        trustee: .everyone
                    ),
                    AccessControlEntry(kind: .allowed, accessMask: AllRights.file, trustee: owner),
                ],
                isProtected: true
            )
            try await connection.setSecurityDescriptor(
                SMBSecurityDescriptor(discretionaryAccessControlList: list),
                path: path
            )
            #expect(try await connection.securityDescriptor(path: path).discretionaryAccessControlList == list)
        }
    }

    @Test("reading a descriptor and setting it back changes nothing, inheritance included")
    func readAndSetBack() async throws {
        try await withFile { connection, path in
            let owner = try await #require(connection.securityDescriptor(path: path).owner)
            try await connection.setSecurityDescriptor(
                SMBSecurityDescriptor(discretionaryAccessControlList: AccessControlList(
                    entries: [
                        AccessControlEntry(kind: .allowed, accessMask: AllRights.file, trustee: owner),
                        AccessControlEntry(
                            kind: .allowed,
                            flags: [.inherited],
                            accessMask: [.readData, .readControl],
                            trustee: .everyone
                        ),
                    ],
                    isAutoInherited: true
                )),
                path: path
            )
            let before = try await connection.securityDescriptor(path: path)
            #expect(before.discretionaryAccessControlList?.isAutoInherited == true)
            #expect(before.discretionaryAccessControlList?.isProtected == false)

            try await connection.setSecurityDescriptor(
                SMBSecurityDescriptor(discretionaryAccessControlList: before.discretionaryAccessControlList),
                path: path
            )
            #expect(try await connection.securityDescriptor(path: path) == before)
        }
    }

    @Test("the descriptor of a missing item is an error, and the connection stays usable")
    func missingItem() async throws {
        let connection = try await windowsShareConnection()
        defer { try? await connection.close() }
        let error = await #expect(throws: SMBError.self) {
            try await connection.securityDescriptor(path: uniquePath("missing"))
        }
        #expect(error?.isNotFound == true)
        #expect(try await connection.stat(path: "report.txt") != nil)
    }
}

private enum AllRights {
    /// `FILE_ALL_ACCESS`. Servers turn ``SMBSecurityDescriptor/AccessMask/genericAll`` into it.
    static let file = SMBSecurityDescriptor.AccessMask(rawValue: 0x001F_01FF)
}
