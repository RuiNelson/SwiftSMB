import Foundation
import SwiftSMB
import Testing

@Suite(.tags(.integration), .serverConcurrencyLimit)
struct CookbookFilePropertiesTests {
    @Test("attributes compiles and runs")
    func attributes() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let attrs = try await connection.attributes(path: "report.pdf")
        if attrs.contains(.hidden) {
            _ = "File is hidden"
        }
        if attrs.contains(.readOnly) {
            _ = "File is read-only"
        }
        if attrs.contains(.archive) {
            _ = "Archive bit is set"
        }
    }

    @Test("changeAttributes compiles and runs")
    func changeAttributes() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let remote = uniquePath("cookbook-attrs") + ".pdf"
        defer { try? await connection.deleteFile(path: remote) }
        try await connection.dumpToFile(Data("x".utf8), path: remote)
        try await connection.changeAttributes(path: remote) { attrs in
            attrs.union([.hidden, .readOnly])
        }
        try await connection.changeAttributes(path: remote) { attrs in
            attrs.subtracting(.hidden)
        }
        try await connection.changeAttributes(path: remote) { attrs in
            attrs.symmetricDifference(.archive)
        }
    }

    @Test("changeDate compiles and runs")
    func changeDate() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let remote = uniquePath("cookbook-dates") + ".pdf"
        defer { try? await connection.deleteFile(path: remote) }
        try await connection.dumpToFile(Data("x".utf8), path: remote)
        let now = Date()
        try await connection.changeDate(path: remote, write: now)
        try await connection.changeDate(
            path: remote,
            creation: now,
            access: now
        )
        try await connection.changeDate(
            path: remote,
            creation: now,
            change: now,
            write: now,
            access: now
        )
        try await connection.changeDate(
            path: remote,
            creation: now,
            change: now,
            write: now,
            access: now
        )
    }

    @Test("read timestamps via stat compiles and runs")
    func readTimestampsViaStat() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let info = try await connection.stat(path: "report.pdf")
        _ = info.birthTime
        _ = info.modificationTime
        _ = info.accessTime
        _ = info.changeTime
    }

    @Test("statFilesystem properties compiles and runs")
    func statFilesystemProperties() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let fs = try await connection.filesystemStat()
        _ = UInt64(fs.blockSize) * fs.blocks
        _ = fs.freeBytes
        _ = fs.availableBytes
        _ = fs.maximumNameLength
    }

    @Test("truncateFile by path compiles and runs")
    func truncateFileByPath() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let remote = uniquePath("cookbook-truncate-prop") + ".log"
        defer { try? await connection.deleteFile(path: remote) }
        try await connection.dumpToFile(Data("app log".utf8), path: remote)
        try await connection.truncateFile(path: remote, toSize: 0)
        try await connection.truncateFile(path: remote, toSize: 1024)
    }

    @Test("truncate via handle compiles and runs")
    func truncateViaHandle() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let remote = uniquePath("cookbook-truncate-handle") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }
        try await connection.dumpToFile(Data("1234567890".utf8), path: remote)
        let file = try await connection.openFile([.read, .write], path: remote)
        defer { try? await file.close() }
        try await file.truncate(toSize: 1024)
    }
}
