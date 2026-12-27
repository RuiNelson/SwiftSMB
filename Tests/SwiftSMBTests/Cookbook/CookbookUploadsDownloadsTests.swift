import Foundation
import SwiftSMB
import Testing

@Suite(.tags(.integration), .serverConcurrencyLimit)
struct CookbookUploadsDownloadsTests {
    @Test("upload with maxBlockSize compiles and runs")
    func uploadWithBufferSize() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }

        let localURL = try cookbookTemporaryFileURL()
        defer { try? FileManager.default.removeItem(at: localURL) }
        try Data("report".utf8).write(to: localURL)

        let remote = uniquePath("cookbook-upload-chunk") + ".pdf"
        defer { try? await connection.deleteFile(path: remote) }

        try await connection.upload(
            from: localURL,
            to: remote,
            maxBlockSize: 256 * 1024
        ) { _, _, _, _ in true }
    }

    @Test("download compiles and runs")
    func download() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("cookbook-download") + ".pdf"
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
            return true
        }
    }

    @Test("loadFile compiles and runs")
    func loadFile() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let data = try await connection.loadFile(path: "report.pdf")
        _ = data.count
    }

    @Test("dumpToFile compiles and runs")
    func dumpToFile() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let payload = Data("Hello, SMB!".utf8)
        let remote = uniquePath("cookbook-dump") + ".txt"
        defer { try? await connection.deleteFile(path: remote) }
        try await connection.dumpToFile(payload, path: remote)
    }

    @Test("dumpToFile with flags compiles and runs")
    func dumpToFileWithFlags() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let payload = Data("Hello, SMB!".utf8)
        let remote = uniquePath("cookbook-append") + ".txt"
        defer { try? await connection.deleteFile(path: remote) }
        try await connection.dumpToFile(payload, path: remote)
        try await connection.dumpToFile(
            payload,
            path: remote,
            flags: [.write, .create, .append]
        )
    }

    @Test("acceptedReadBlockSize compiles and runs")
    func acceptedReadBlockSize() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let maxRead = try await connection.acceptedReadBlockSize(128 * 1024 * 1024)
        _ = maxRead
        let data = try await connection.loadFile(path: "report.pdf", chunkSize: maxRead)
        _ = data.count
    }

    @Test("stream transfers compile and run")
    func streamTransfers() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("cookbook-stream") + ".txt"
        defer { try? await connection.deleteFile(path: remote) }

        let payload = Data("Hello, SMB!".utf8)
        let input = InputStream(data: payload)

        try await connection.upload(
            from: input,
            to: remote,
            length: FileSize(payload.count)
        ) { completed, total, _, _ in
            _ = completed
            _ = total
            return true
        }

        let output = OutputStream.toMemory()

        try await connection.download(from: remote, to: output) { completed, total, _, _ in
            _ = completed
            _ = total
            return true
        }

        let downloaded = output.property(forKey: .dataWrittenToMemoryStreamKey) as? Data
        output.close()
        #expect(downloaded == payload)
    }
}
