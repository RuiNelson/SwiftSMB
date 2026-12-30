@testable import SwiftSMB
import Foundation
import Testing

/// Requests that libsmb2 cannot seal, and frees without sending. Run them with AddressSanitizer too (`asan.sh`).
@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SealFailureTests {
    private func withFailingSeal(_ body: (SMBClient, Bridge.Context) async throws -> Void) async throws {
        let client = try await SMBClient(
            SMBLocation(host: testServerHost),
            share: TestShare.private,
            credentials: SMBCredentials(user: TestCredentials.user, password: TestCredentials.password),
            configuration: SMBConfiguration(encryption: .required)
        )
        let context = try client.requireContext()
        try await body(client, context)
        try? await client.close()
    }

    @Test("a lock that cannot be sealed fails")
    func lock() async throws {
        try await withFailingSeal { client, context in
            let file = try await client.openFile(.read, path: "secret.txt")
            context.raw.pointee.enc_keys_ready = 0
            await #expect(throws: SMBError.self) { try await file.lock(.shared, nonBlocking: false) }
        }
    }

    @Test("a notification request that cannot be sealed fails")
    func notification() async throws {
        try await withFailingSeal { _, context in
            let directory = try await Bridge.open(
                context: context,
                path: "",
                flags: Bridge.OpenFlags(.readOnly, options: [.directory])
            )
            context.raw.pointee.enc_keys_ready = 0
            let result = SendableBox<Result<[Bridge.NotifyChange], SMBError>?>(nil)
            let request = try await Bridge.notifyChange(context: context, directory: directory) { result.value = $0 }
            #expect(!request.state.isPending)
            #expect(throws: SMBError.self) { try result.value?.get() }
        }
    }
}
