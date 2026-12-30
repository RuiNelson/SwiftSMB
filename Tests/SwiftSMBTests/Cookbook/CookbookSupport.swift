import Foundation
import SwiftSMB

let cookbookServerHost = "localhost:44445"
let cookbookServer = SMBLocation(host: cookbookServerHost)
let cookbookCredentials = SMBCredentials(user: "Anna", password: "1987")
let cookbookShare = "Documents"

func cookbookConnection() async throws -> SMBClient {
    try await SMBClient(
        cookbookServer,
        share: cookbookShare,
        credentials: cookbookCredentials
    )
}

func cookbookTemporaryFileURL() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    FileManager.default.createFile(atPath: url.path, contents: nil)
    return url
}
