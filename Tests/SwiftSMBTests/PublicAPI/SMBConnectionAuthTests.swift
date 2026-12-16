import Foundation
import SwiftSMB
import Testing

@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBConnectionAuthTests {
    @Test("connect with wrong password throws logon failure")
    func connectWithWrongPasswordThrowsLogonFailure() async throws {
        let server = SMB.Server(host: testServerHost)
        let credentials = SMB.Credentials(
            user: TestCredentials.user,
            password: "wrong_password"
        )

        do {
            _ = try await SMB.connect(
                server: server,
                credentials: credentials,
                share: TestShare.private
            )
            Issue.record("Expected connection to fail with wrong password")
        }
        catch let error as SMB.Error {
            #expect(error.operation == "smb2_connect_share")
            switch error {
            case let .ntStatus(status, _, _, _):
                #expect(status == .logonFailure)
            default:
                Issue.record("Expected .logonFailure, got \(error)")
            }
        }
    }

    @Test("connect without credentials to private share throws logon failure")
    func connectWithoutCredentialsToPrivateShareThrowsLogonFailure() async throws {
        let server = SMB.Server(host: testServerHost)

        do {
            _ = try await SMB.connect(
                server: server,
                share: TestShare.private
            )
            Issue.record("Expected connection to fail without credentials")
        }
        catch let error as SMB.Error {
            #expect(error.operation == "smb2_connect_share")
            switch error {
            case let .ntStatus(status, _, _, _):
                #expect([SMB.SMBStatus.logonFailure, .accessDenied].contains(status))
            default:
                Issue.record("Expected .logonFailure or .accessDenied, got \(error)")
            }
        }
    }
}
