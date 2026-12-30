@testable import SwiftSMB
import Foundation
import Testing

/// What a compound leaves behind on the server.
@Suite(.tags(.integration), .serverConcurrencyLimit)
struct CompoundTests {
    /// Runs `body` with a new file, and then checks that nothing has it open: only then can it be opened for oneself.
    private func withFile(_ body: (Bridge.Context, String) async throws -> Void) async throws {
        try await withPublicShare { context in
            let path = uniquePath("compound")
            let flags = Bridge.OpenFlags(.writeOnly, options: [.create, .exclusive])
            try await Bridge.close(context: context, file: Bridge.open(context: context, path: path, flags: flags))
            defer { try? await Bridge.unlink(context: context, path: path) }
            try await body(context, path)
            let file = try await Bridge.open(context: context, path: path, sharing: [])
            try await Bridge.close(context: context, file: file)
        }
    }

    /// Opens the file without sharing it, and closes it in the same compound.
    ///
    /// - Parameter missingPath: What to open in between, if anything. Samba fails the requests after an open that fails
    /// with the same error, the close of the first file among them. Other servers may do so after any request.
    private func openAndClose(
        context: Bridge.Context,
        path: String,
        missingPath: String? = nil
    ) throws -> Bridge.Compound {
        let compound = Bridge.Compound(context: context, operation: "test")
        _ = try compound.open(Bridge.OpenRequest(path: path, access: .readData, sharing: []))
        if let missingPath {
            _ = try compound.open(Bridge.OpenRequest(path: missingPath, access: .readData))
        }
        try compound.close()
        return compound
    }

    @Test("a compound closes what it opened")
    func closes() async throws {
        try await withFile { context, path in
            try await Bridge.perform(context: context) {
                try openAndClose(context: context, path: path).run()
            }
        }
    }

    @Test("a compound whose close fails closes the file with another request before it finishes")
    func closesAfterFailedClose() async throws {
        try await withFile { context, path in
            let alone = await #expect(throws: SMBError.self) {
                try await Bridge.perform(context: context) {
                    try openAndClose(context: context, path: path, missingPath: path + ".missing").run()
                }
            }
            #expect(alone?.isNotFound == true)
        }
        try await withFile { context, path in
            let overlapped = await #expect(throws: SMBError.self) {
                try await Bridge.ask(context: context, requestCount: 3) { context in
                    try (openAndClose(context: context, path: path, missingPath: path + ".missing"), {
                    })
                }
            }
            #expect(overlapped?.isNotFound == true)
        }
    }

    @Test("a request that fails between the open and the close leaves the file closed")
    func closesAfterFailedRequest() async throws {
        try await withFile { context, path in
            // The file is empty, so there is nothing to read.
            let part = try await Bridge.readPart(context: context, path: path, offset: 100, count: 10)
            #expect(part.data?.isEmpty == true)
        }
    }

    @Test("a compound that is not sent frees its requests")
    func unsent() async throws {
        try await withFile { context, path in
            try await Bridge.perform(context: context) {
                _ = try openAndClose(context: context, path: path)
            }
        }
    }
}
