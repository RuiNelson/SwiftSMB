import Foundation
import SwiftSMB
import Testing

private typealias AccessControlEntry = SMBSecurityDescriptor.AccessControlEntry
private typealias AccessControlList = SMBSecurityDescriptor.AccessControlList

/// What the server tells about an item besides its stat.
@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBInspectionTests {
    // MARK: Access

    @Test("the owner of an item may do everything with it", arguments: ["report.txt", "Reports", ""])
    func accessToOwnItems(path: String) async throws {
        let connection = try await windowsShareConnection()
        defer { try? await connection.close() }
        let rights = try await connection.accessRights(path: path)
        #expect(rights.isSuperset(of: [.readData, .writeData, .appendData, .writeAttributes, .readControl, .writeDACL]))
        // Each right comes on its own.
        #expect(rights.isDisjoint(with: [.genericAll, .genericRead, .genericWrite, .maximumAllowed]))
    }

    @Test("access follows the access-control list")
    func accessFollowsList() async throws {
        let connection = try await windowsShareConnection()
        defer { try? await connection.close() }
        let path = uniquePath("rights") + ".txt"
        try await connection.dumpToFile(Data("text".utf8), path: path)
        defer { try? await connection.deleteFile(path: path) }

        let list = AccessControlList(entries: [
            AccessControlEntry(kind: .denied, accessMask: [.writeData, .appendData], trustee: .everyone),
            AccessControlEntry(kind: .allowed, accessMask: [.readData, .writeData, .readControl], trustee: .everyone),
        ])
        try await connection.setSecurityDescriptor(
            SMBSecurityDescriptor(discretionaryAccessControlList: list),
            path: path
        )
        let rights = try await connection.accessRights(path: path)
        #expect(rights.contains([.readData, .readControl]))
        #expect(rights.isDisjoint(with: [.writeData, .appendData]))
        await #expect(throws: SMBError.self) { try await connection.openFile(.write, path: path) }
    }

    @Test("a read-only share takes the rights to write away")
    func accessToReadOnlyShare() async throws {
        let connection = try await SMBClient(SMBLocation(host: testServerHost), share: TestShare.readonly)
        defer { try? await connection.close() }
        let path = try #require(try await connection.listDirectory(path: "").first { $0.stat.type == .file }).path
        let rights = try await connection.accessRights(path: path)
        #expect(rights.contains(.readData))
        #expect(rights.isDisjoint(with: [.writeData, .appendData, .delete]))
    }

    @Test("an item the server refuses to open gives no rights")
    func noAccess() async throws {
        let connection = try await windowsShareConnection()
        defer { try? await connection.close() }
        #expect(try await connection.accessRights(path: "Locked/secret.txt") == [])
    }

    @Test("asking for the rights to an open file neither fails nor breaks its lease")
    func accessToOpenFile() async throws {
        let connection = try await windowsShareConnection()
        defer { try? await connection.close() }
        let other = try await connection.fork()
        defer { try? await other.close() }
        let path = uniquePath("rights-open") + ".txt"
        let file = try await connection.openFile([.read, .write, .create], path: path, opLock: .batch)
        defer { try? await connection.deleteFile(path: path) }
        #expect(try await other.accessRights(path: path).contains(.writeData))
        try await file.write(Data("still open".utf8))
        try await file.close()
    }

    // MARK: Canonical path

    @Test("a path comes back with the case the server stores", arguments: [
        ("REPORTS", "Reports"),
        ("Report.TXT", "report.txt"),
        ("reports", "Reports"),
        ("/Reports/", "Reports"),
        ("", ""),
    ])
    func canonicalPath(path: String, expected: String) async throws {
        let connection = try await windowsShareConnection()
        defer { try? await connection.close() }
        #expect(try await connection.canonicalPath(path: path) == expected)
    }

    @Test("every component of a path is canonical, whatever its characters")
    func canonicalNestedPath() async throws {
        let connection = try await windowsShareConnection()
        defer { try? await connection.close() }
        let root = uniquePath("Canonical")
        defer { try? await connection.delete(path: root) }
        // The last name starts with a combining mark, which forms one `Character` with the separator before it.
        let path = root + "/Fotografias de Verão/\u{301}Água 📷.JPG"
        try await connection.createDirectory(path: root + "/Fotografias de Verão", makePath: true)
        try await connection.dumpToFile(Data(), path: path)
        #expect(try await connection.canonicalPath(path: path.lowercased()) == path)
    }

    // MARK: Errors

    @Test("a missing item is an error, and the connection stays usable")
    func missingItem() async throws {
        let connection = try await windowsShareConnection()
        defer { try? await connection.close() }
        let path = uniquePath("missing")
        let rightsError = await #expect(throws: SMBError.self) { try await connection.accessRights(path: path) }
        #expect(rightsError?.isNotFound == true)
        let pathError = await #expect(throws: SMBError.self) { try await connection.canonicalPath(path: path) }
        #expect(pathError?.isNotFound == true)
        #expect(try await connection.stat(path: "report.txt") != nil)
    }
}
