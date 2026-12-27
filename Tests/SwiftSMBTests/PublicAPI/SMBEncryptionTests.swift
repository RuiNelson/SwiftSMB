import Foundation
import SwiftSMB
import Testing

/// Round trips over sealed and signed (AES-128-CMAC) sessions. The test server seals SMB 3.0 and 3.0.2 with AES-128-CCM
/// and SMB 3.1.1 with AES-128-GCM, its first choice. The server checks every tag and signature the client sends, and
/// the client checks the server's, so a wrong byte in either direction fails the transfer. The payload spans several
/// PDUs and ends in a partial AES block.
@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBEncryptionTests {
    private static let payloadSize = 3 * 1024 * 1024 + 37

    @Test("an encrypted session reads back what it wrote", arguments: [
        SMBConfiguration.Dialect.smb3_00,
        .smb3_02,
        .smb3_11,
    ])
    func encryptedRoundTrip(dialect: SMBConfiguration.Dialect) async throws {
        try await roundTrip(configuration: SMBConfiguration(dialect: .exact(dialect), encryption: .required))
    }

    @Test("a signed session reads back what it wrote", arguments: [SMBConfiguration.Dialect.smb3_00, .smb3_11])
    func signedRoundTrip(dialect: SMBConfiguration.Dialect) async throws {
        try await roundTrip(
            configuration: SMBConfiguration(dialect: .exact(dialect), encryption: .disabled, signing: .required)
        )
    }

    private func roundTrip(configuration: SMBConfiguration) async throws {
        let connection = try await SMBClient(
            SMBLocation(host: testServerHost),
            share: TestShare.private,
            credentials: SMBCredentials(user: TestCredentials.user, password: TestCredentials.password),
            configuration: configuration
        )
        defer { try? await connection.close() }

        let payload = Self.randomPayload(size: Self.payloadSize)
        let path = uniquePath("encryption")
        defer { try? await connection.deleteFile(path: path) }

        let file = try await connection.openFile([.read, .write, .create, .truncate], path: path)
        try await file.write(payload)
        let readBack = try await file.pread(upTo: FileSize(payload.count), at: 0)
        try await file.close()

        #expect(readBack?.count == payload.count)
        #expect(readBack == payload)
    }

    private static func randomPayload(size: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        var data = Data(count: size)
        data.withUnsafeMutableBytes { buffer in
            for index in buffer.indices {
                buffer[index] = generator.next()
            }
        }
        return data
    }
}
