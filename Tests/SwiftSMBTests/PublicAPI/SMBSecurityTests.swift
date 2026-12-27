import SwiftSMB
import Testing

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
            discretionaryAccessControlList: SMBSecurityDescriptor.AccessControlList(entries: [
                SMBSecurityDescriptor.AccessControlEntry(
                    kind: .allowed,
                    accessMask: .genericAll,
                    trustee: .everyone
                ),
            ])
        )
        try await connection.setSecurityDescriptor(descriptor, path: path)
    }
}
