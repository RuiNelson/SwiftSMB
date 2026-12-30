import Foundation
import SwiftSMB
import Testing

@Suite(.tags(.integration), .serverConcurrencyLimit)
struct CookbookHandlesTests {
    @Test("negotiated dialect compiles and runs")
    func negotiatedDialect() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }

        print("Connected using \(connection.negotiatedDialect)")
        if connection.negotiatedDialect < .smb3_00 {
            print("This connection cannot be encrypted")
        }
    }

    @Test("openFile and read compiles and runs")
    func openFileAndRead() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let file = try await connection.openFile([.read], path: "report.pdf")
        defer { try? await file.close() }
        let data = try await file.readAll() ?? Data()
        _ = data.count
    }

    @Test("openFile with access mode and options compiles and runs")
    func openFileWithAccessModeAndOptions() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let remote = uniquePath("cookbook-log") + ".txt"
        defer { try? await connection.deleteFile(path: remote) }
        let file = try await connection.openFile([.read, .write, .create, .append], path: remote)
        do { try? await file.close() }
    }

    @Test("read upTo compiles and runs")
    func readUpTo() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let file = try await connection.openFile([.read], path: "report.pdf")
        defer { try? await file.close() }
        let chunk = try await file.read(upTo: 65536)
        _ = chunk?.count
    }

    @Test("seek and read at offset compiles and runs")
    func seekAndReadAtOffset() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let file = try await connection.openFile([.read], path: "report.pdf")
        defer { try? await file.close() }
        let info = try await file.stat
        try await file.seek(offset: 0, from: .start)
        let header = try await file.read(upTo: 1024)
        _ = header?.count
        try await file.seek(offset: info.size - 1024, from: .start)
        let footer = try await file.read(upTo: 1024)
        _ = footer?.count
    }

    @Test("read at explicit offsets compiles and runs")
    func readAtExplicitOffsets() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let file = try await connection.openFile([.read], path: "report.pdf")
        defer { try? await file.close() }
        let info = try await file.stat
        async let header = file.pread(upTo: 1024, at: 0)
        async let footer = file.pread(upTo: 1024, at: info.size - 1024)
        let (first, last) = try await (header, footer)
        #expect(first?.count == 1024)
        #expect(last?.count == 1024)
    }

    @Test("write and seek compiles and runs")
    func writeAndSeek() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let remote = uniquePath("cookbook-output") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }
        let file = try await connection.openFile([.write, .create, .truncate], path: remote)
        defer { try? await file.close() }
        try await file.write(Data("Hello, World!".utf8))
        try await file.seek(offset: 4096, from: .start)
        try await file.write(Data("at offset".utf8))
    }

    @Test("seek origins compiles and runs")
    func seekOrigins() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let remote = uniquePath("cookbook-seek") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }
        let file = try await connection.openFile([.read, .write, .create, .truncate], path: remote)
        defer { try? await file.close() }
        try await file.write(Data("0123456789".utf8))
        try await file.seek(offset: 0, from: .start)
        try await file.seek(offset: 1024, from: .current)
        try await file.seek(offset: 0, from: .end)
    }

    @Test("truncate handle compiles and runs")
    func truncateHandle() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let remote = uniquePath("cookbook-truncate") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }
        try await connection.dumpToFile(Data("1234567890".utf8), path: remote)
        let file = try await connection.openFile([.read, .write], path: remote)
        defer { try? await file.close() }
        try await file.truncate(toSize: 1024)
    }

    @Test("sync handle compiles and runs")
    func syncHandle() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let remote = uniquePath("cookbook-sync") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }
        let file = try await connection.openFile([.write, .create, .truncate], path: remote)
        defer { try? await file.close() }
        try await file.write(Data("sync me".utf8))
        try await file.fsync()
    }

    @Test("openDirectory and readNext compiles and runs")
    func openDirectoryAndReadNext() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let directory = try await connection.openDirectory(path: "Anna/Inbox")
        defer { await directory.close() }
        while let entry = try await directory.readNext() {
            _ = entry.name
            _ = entry.stat.size
        }
    }

    @Test("openDirectory and readAll compiles and runs")
    func openDirectoryAndReadAll() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let directory = try await connection.openDirectory(path: "Anna/Inbox")
        defer { await directory.close() }
        let entries = try await directory.readAll()
        for entry in entries {
            _ = entry.name
        }
    }

    @Test("directory contains(where:) compiles and runs")
    func directoryContains() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let directory = try await connection.openDirectory(path: "Anna/Inbox")
        defer { await directory.close() }
        let hasPDF = try await directory.contains { $0.name.hasSuffix(".pdf") }
        _ = hasPDF

        try await directory.rewind()
        let catalog = CookbookBackupCatalog()
        let hasNewFile = try await directory.contains { entry in
            await !catalog.contains(entry.name)
        }
        _ = hasNewFile
    }

    @Test("directory tell and seek compiles and runs")
    func directoryTellAndSeek() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let directory = try await connection.openDirectory(path: "Anna/Inbox")
        defer { await directory.close() }
        let mark = try await directory.tell()
        _ = try await directory.readNext()
        _ = try await directory.readNext()
        try await directory.seek(to: mark)
    }

    @Test("directory rewind compiles and runs")
    func directoryRewind() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let directory = try await connection.openDirectory(path: "Anna/Inbox")
        defer { await directory.close() }
        try await directory.rewind()
    }

    @Test("close handles compiles and runs")
    func closeHandles() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let file = try await connection.openFile([.read], path: "report.pdf")
        try await file.close()
        let directory = try await connection.openDirectory(path: "Anna/Inbox")
        await directory.close()
    }

    @Test("lock exclusive compiles and runs")
    func lockExclusive() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let remote = uniquePath("cookbook-lock") + ".txt"
        defer { try? await connection.deleteFile(path: remote) }
        try await connection.dumpToFile(Data("lock test".utf8), path: remote)
        let file = try await connection.openFile([.read, .write], path: remote)
        defer { try? await file.close() }
        try await file.lock(.exclusive, nonBlocking: false)
        try await file.unlock()
    }

    @Test("libsmb2 version compiles and runs")
    func libsmb2Version() {
        let description = "libsmb2 \(SMBClient.libsmb2Version)"
        #expect(description == "libsmb2 7.0.0")
    }

    @Test("lease breaks compile and run", .timeLimit(.minutes(1)))
    func leaseBreaks() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let other = try await cookbookConnection()
        defer { try? await other.close() }
        let remote = uniquePath("cookbook-lease") + ".docx"
        defer { try? await connection.deleteFile(path: remote) }
        try await connection.dumpToFile(Data("lease test".utf8), path: remote)

        let file = try await connection.openFile(
            [.read, .write],
            path: remote,
            opLock: .lease([.readCaching, .writeCaching, .handleCaching])
        )
        defer { try? await file.close() }

        let (listening, listeningContinuation) = AsyncStream<Void>.makeStream()
        let breaks = Task {
            var count = 0
            var iterator = file.opLockBreaks.makeAsyncIterator()
            listeningContinuation.yield()
            while let opLockBreak = try await iterator.next() {
                if case let .lease(_, to) = opLockBreak.change, !to.contains(.writeCaching) {
                    _ = try await file.write(Data())
                }
                if opLockBreak.requiresAcknowledgement {
                    try await file.acknowledgeOpLockBreak()
                }
                count += 1
                break
            }
            return count
        }
        for await _ in listening {
            break
        }

        let conflicting = try await other.openFile([.read, .write], path: remote)
        try await conflicting.close()
        #expect(try await breaks.value == 1)
    }

    @Test("lock shared compiles and runs")
    func lockShared() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let file = try await connection.openFile([.read], path: "report.pdf")
        defer { try? await file.close() }
        try await file.lock(.shared, nonBlocking: false)
        let data = try await file.readAll() ?? Data()
        _ = data.count
        try await file.unlock()
    }

    @Test("lock nonBlocking compiles and runs")
    func lockNonBlocking() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let remote = uniquePath("cookbook-lock-nb") + ".txt"
        defer { try? await connection.deleteFile(path: remote) }
        try await connection.dumpToFile(Data("lock test".utf8), path: remote)
        let file = try await connection.openFile([.read, .write], path: remote)
        defer { try? await file.close() }
        try await file.lock(.exclusive, nonBlocking: true)
        try await file.unlock()
    }

    @Test("cancel blocking lock compiles and runs", .timeLimit(.minutes(1)))
    func cancelBlockingLock() async throws {
        let owner = try await cookbookConnection()
        defer { try? await owner.close() }
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let remote = uniquePath("cookbook-lock-cancel") + ".txt"
        defer { try? await owner.deleteFile(path: remote) }
        try await owner.dumpToFile(Data("lock test".utf8), path: remote)
        let ownerFile = try await owner.openFile([.read, .write], path: remote)
        defer { try? await ownerFile.close() }
        try await ownerFile.lock(.exclusive, nonBlocking: true)
        let file = try await connection.openFile([.read, .write], path: remote)
        defer { try? await file.close() }

        let lockTask = Task {
            try await file.lock(.exclusive, nonBlocking: false)
        }
        lockTask.cancel()
        await #expect(throws: CancellationError.self) { try await lockTask.value }
    }

    @Test("lock with range compiles and runs")
    func lockWithRange() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let remote = uniquePath("cookbook-lock-range") + ".txt"
        defer { try? await connection.deleteFile(path: remote) }
        try await connection.dumpToFile(Data("lock test".utf8), path: remote)
        let file = try await connection.openFile([.read, .write], path: remote)
        defer { try? await file.close() }
        try await file.lock(.exclusive, nonBlocking: false, range: 1024 ..< 2048)
        try await file.unlock(range: 1024 ..< 2048)
    }

    @Test("sharing an open file compiles and runs")
    func sharing() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let path = uniquePath("cookbook-sharing") + ".pdf"
        try await connection.dumpToFile(Data("x".utf8), path: path)
        defer { try? await connection.deleteFile(path: path) }

        let shared = try await connection.openFile(.read, path: path, sharing: [.read, .write, .delete])
        try await shared.close()
        let exclusive = try await connection.openFile([.read, .write], path: path, sharing: [])
        try await exclusive.close()
    }

    @Test("working with a sparse file compiles and runs")
    func sparseFile() async throws {
        let connection = try await windowsShareConnection()
        defer { try? await connection.close() }
        let path = uniquePath("cookbook-sparse") + ".img"
        let disk = try await connection.openFile([.read, .write, .create], path: path)
        defer { try? await connection.deleteFile(path: path) }
        try await disk.setSparse(true)
        try await disk.truncate(toSize: 64 << 30)
        try await disk.pwrite(Data("boot".utf8), at: 0)
        try await disk.zero(1 << 20 ..< 2 << 20)

        var allocated: FileSize = 0
        for range in try await disk.allocatedRanges() {
            _ = "\(range.count) bytes at \(range.lowerBound)"
            allocated += range.upperBound - range.lowerBound
        }
        #expect(allocated < 1 << 20)
        #expect(try await disk.stat.size == 64 << 30)
        try await disk.close()
    }

    @Test("listing and opening named streams compiles and runs")
    func namedStreams() async throws {
        let connection = try await windowsShareConnection()
        defer { try? await connection.close() }
        let path = uniquePath("cookbook-streams") + ".pdf"
        try await connection.dumpToFile(Data("x".utf8), path: path)
        defer { try? await connection.deleteFile(path: path) }

        let note = try await connection.openFile([.write, .create], path: path, stream: "note")
        try await note.write(Data("Ask Anna about page 3".utf8))
        try await note.close()

        for stream in try await connection.streams(path: path) {
            #expect("\(stream.name): \(stream.size) bytes" == "note: 21 bytes")
        }
        #expect(try await connection.filesystemStat().flags.contains(.namedStreams))
    }
}

/// The `catalog` actor from the `contains(where:)` example in the file and directory handles article
/// (`FileAndDirectoryHandles.md`).
private actor CookbookBackupCatalog {
    private let names: Set<String> = []

    func contains(_ name: String) -> Bool {
        names.contains(name)
    }
}
