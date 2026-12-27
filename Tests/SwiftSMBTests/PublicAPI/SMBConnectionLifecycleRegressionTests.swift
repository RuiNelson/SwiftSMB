import Foundation
import SwiftSMB
import Testing

@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBConnectionLifecycleRegressionTests {
    @Test("itemExists returns false when an ancestor directory is missing")
    func missingAncestorReturnsFalse() async throws {
        let connection = try await SMBClient(SMBLocation(host: testServerHost), share: TestShare.public)
        defer { try? await connection.close() }

        let missingPath = uniquePath("missing-parent") + "/missing-child.txt"
        #expect(try await connection.itemExists(path: missingPath) == .false)
    }

    @Test("disconnect marks open file and directory handles closed")
    func disconnectClosesPublicHandles() async throws {
        let setupConnection = try await SMBClient(SMBLocation(host: testServerHost), share: TestShare.public)
        defer { try? await setupConnection.close() }
        let root = uniquePath("handle-disconnect")
        try await setupConnection.createDirectory(path: root)
        defer { try? await setupConnection.delete(path: root) }

        let connection = try await SMBClient(SMBLocation(host: testServerHost), share: TestShare.public)
        defer { try? await connection.close() }
        let file = try await connection.openFile([.read, .write, .create, .exclusive], path: root + "/file.txt")
        let directory = try await connection.openDirectory(path: root)
        #expect(!file.closed)
        #expect(!directory.closed)

        try await connection.close()
        #expect(file.closed)
        #expect(directory.closed)
    }
}
