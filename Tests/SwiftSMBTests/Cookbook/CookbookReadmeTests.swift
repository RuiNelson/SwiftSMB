import Foundation
import SwiftSMB
import Testing

@Suite(.tags(.integration), .serverConcurrencyLimit)
struct CookbookReadmeTests {
    @Test("listShares compiles and runs")
    func listSharesCompilesAndRuns() async throws {
        let server = SMBLocation(host: cookbookServerHost)
        let credentials = SMBCredentials(user: "Anna", password: "1987")
        let shares = try await SMBClient.listShares(
            server,
            credentials: credentials
        )
        for share in shares {
            _ = share.name
        }
    }

    @Test("connect compiles and runs")
    func connectCompilesAndRuns() async throws {
        let server = SMBLocation(host: cookbookServerHost)
        let credentials = SMBCredentials(user: "Anna", password: "1987")
        let connection = try await SMBClient(
            server,
            share: "Documents",
            credentials: credentials
        )
        defer { try? await connection.close() }
        _ = connection.closed
    }

    @Test("fork compiles and runs")
    func forkCompilesAndRuns() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }

        let secondConnection = try await connection.fork()
        defer { try? await secondConnection.close() }
        _ = secondConnection.closed
    }

    @Test("listDirectory compiles and runs")
    func listDirectoryCompilesAndRuns() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let entries = try await connection.listDirectory(path: "Anna/Inbox")
        let reports = try await connection.listDirectory(path: "Anna/Inbox", matching: "*.pdf")
        #expect(!reports.isEmpty)
        #expect(reports.allSatisfy { $0.name.lowercased().hasSuffix(".pdf") })
        for entry in entries {
            _ = entry.name
        }
    }

    @Test("upload compiles and runs")
    func uploadCompilesAndRuns() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }

        let localURL = try cookbookTemporaryFileURL()
        defer { try? FileManager.default.removeItem(at: localURL) }
        try Data("report".utf8).write(to: localURL)

        let remote = uniquePath("cookbook-readme-upload") + ".pdf"
        defer { try? await connection.deleteFile(path: remote) }

        try await connection.upload(
            from: localURL,
            to: remote
        ) { completed, total, blockSize, elapsed in
            let speed = Double(blockSize) / elapsed
            _ = speed
            return true
        }
    }

    @Test("download compiles and runs")
    func downloadCompilesAndRuns() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("cookbook-readme-download") + ".pdf"
        defer { try? await connection.deleteFile(path: remote) }
        try await connection.dumpToFile(Data("report".utf8), path: remote)

        let localURL = try cookbookTemporaryFileURL()
        try? FileManager.default.removeItem(at: localURL)
        defer { try? FileManager.default.removeItem(at: localURL) }

        try await connection.download(
            from: remote,
            to: localURL
        ) { completed, total, blockSize, elapsed in
            _ = completed
            _ = total
            _ = blockSize
            _ = elapsed
            return true
        }
    }
}
