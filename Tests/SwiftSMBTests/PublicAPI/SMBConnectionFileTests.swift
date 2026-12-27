import Foundation
import SwiftSMB
import Testing

@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBConnectionFileTests {
    @Test("copyFile copies known file") func copyFileCopiesKnownFile() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let destPath = uniquePath("copy") + ".txt"
        defer { try? await connection.deleteFile(path: destPath) }

        try await connection.copyFile(from: TestContent.helloPath, to: destPath)

        let data = try await connection.loadFile(path: destPath)
        #expect(Array(data) == TestContent.helloBytes)
    }

    @Test("write accepts a Data slice with non-zero start index") func writeAcceptsDataSlice() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let path = uniquePath("slice") + ".bin"
        defer { try? await connection.deleteFile(path: path) }

        let full = Data("prefix-payload".utf8)
        let slice = full[full.index(full.startIndex, offsetBy: 7)...]
        #expect(slice.startIndex != 0)

        let file = try await connection.openFile([.write, .create, .truncate], path: path)
        // Chunk size 3 forces multiple write iterations over the slice.
        try await file.write(slice, transferChunkSize: 3)
        try await file.close()

        await #expect(try connection.loadFile(path: path) == Data("payload".utf8))
    }

    @Test("write rejects an empty chunk size") func writeRejectsEmptyChunkSize() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let path = uniquePath("badchunk") + ".bin"
        defer { try? await connection.deleteFile(path: path) }

        let file = try await connection.openFile([.write, .create, .truncate], path: path)
        defer { try? await file.close() }

        await #expect(throws: SMBError.self) {
            try await file.write(Data("x".utf8), transferChunkSize: 0)
        }
    }

    @Test("copyFile throws when destination exists") func copyFileThrowsWhenDestinationExists() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let destPath = uniquePath("copy") + ".txt"
        defer { try? await connection.deleteFile(path: destPath) }

        try await connection.dumpToFile(Data("WRONG CONTENT".utf8), path: destPath)

        await #expect(throws: SMBError.self) {
            try await connection.copyFile(from: TestContent.helloPath, to: destPath)
        }
    }

    @Test("copyFile copies empty file") func copyFileCopiesEmptyFile() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let sourcePath = uniquePath("empty_source") + ".txt"
        let destPath = uniquePath("empty_dest") + ".txt"
        defer {
            try? await connection.deleteFile(path: sourcePath)
            try? await connection.deleteFile(path: destPath)
        }

        try await connection.dumpToFile(Data(), path: sourcePath)

        try await connection.copyFile(from: sourcePath, to: destPath)

        let stat = try await connection.stat(path: destPath)
        #expect(stat.type == .file)
        #expect(stat.size == 0)
    }

    @Test("copyFile copies file larger than the server chunk limit") func copyFileCopiesLargeFile() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let sourcePath = uniquePath("copy_large_src") + ".bin"
        let destPath = uniquePath("copy_large_dst") + ".bin"
        defer {
            try? await connection.deleteFile(path: sourcePath)
            try? await connection.deleteFile(path: destPath)
        }

        // Samba caps COPYCHUNK at 1 MiB per chunk, so this size forces the limit renegotiation path and an uneven final
        // chunk.
        var content = Data(count: 3 * 1024 * 1024 + 12345)
        for index in stride(from: 0, to: content.count, by: 4096) {
            content[index] = UInt8(truncatingIfNeeded: index >> 12)
        }
        try await connection.dumpToFile(content, path: sourcePath)

        try await connection.copyFile(from: sourcePath, to: destPath)

        await #expect(try connection.loadFile(path: destPath) == content)
    }

    @Test("copyFile throws for nonexistent source") func copyFileThrowsForNonexistentSource() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let destPath = uniquePath("copy") + ".txt"
        defer { try? await connection.deleteFile(path: destPath) }

        await #expect(throws: SMBError.self) {
            try await connection.copyFile(from: "nonexistent_\(uniquePath()).txt", to: destPath)
        }
    }

    @Test("copyFile rejects a directory source without creating the destination")
    func copyFileRejectsDirectorySource() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let destPath = uniquePath("copy-dir") + ".txt"
        defer { try? await connection.deleteFile(path: destPath) }

        await #expect(throws: SMBError.invalidArgument(
            cause: .remotePathIsNotAFile,
            onOperation: .smbClientCopyFile
        )) {
            try await connection.copyFile(from: TestContent.testdirPath, to: destPath)
        }
        await #expect(try connection.itemExists(path: destPath) == .false)
    }

    @Test("makeLink with isDirectory creates a directory link or leaves nothing behind")
    func makeLinkDirectoryLinkOrNothing() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let directoryPath = uniquePath("link-target-dir")
        let linkPath = uniquePath("dir-link")
        defer {
            try? await connection.deleteDirectory(path: linkPath)
            try? await connection.deleteDirectory(path: directoryPath)
        }
        try await connection.createDirectory(path: directoryPath)

        // Servers that cannot store a directory symbolic link (the Samba test server answers ACCESS_DENIED) must not
        // leave the empty placeholder directory behind.
        do {
            try await connection.createSymLink(path: linkPath, destination: directoryPath, isDirectory: true)
        }
        catch is SMBError {
            #expect(try await connection.itemExists(path: linkPath) == .false)
            return
        }

        #expect(try await connection.followLink(path: linkPath) == directoryPath)
    }

    @Test("makeLink looks up a directory target when isDirectory is not given")
    func makeLinkLooksUpDirectoryTarget() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let directoryPath = uniquePath("lookup-target-dir")
        let parentPath = uniquePath("lookup-parent")
        let siblingLink = uniquePath("lookup-sibling-link")
        let nestedLink = "\(parentPath)/lookup-nested-link"
        defer {
            try? await connection.deleteDirectory(path: nestedLink)
            try? await connection.deleteFile(path: nestedLink)
            try? await connection.deleteDirectory(path: parentPath)
            try? await connection.deleteDirectory(path: siblingLink)
            try? await connection.deleteFile(path: siblingLink)
            try? await connection.deleteDirectory(path: directoryPath)
        }
        try await connection.createDirectory(path: directoryPath)
        try await connection.createDirectory(path: parentPath)

        // Servers that cannot store a directory link fall back to a file link, so both outcomes read back the same.
        try await connection.createSymLink(path: siblingLink, destination: directoryPath)
        #expect(try await connection.followLink(path: siblingLink) == directoryPath)

        // The target is stored with Windows separators, so it reads back with backslashes.
        try await connection.createSymLink(path: nestedLink, destination: "../\(directoryPath)")
        #expect(try await connection.followLink(path: nestedLink) == "..\\\(directoryPath)")
    }

    @Test("makeLink treats a missing target as a file") func makeLinkMissingTargetIsFile() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let linkPath = uniquePath("dangling-link")
        defer { try? await connection.deleteFile(path: linkPath) }

        let target = uniquePath("does-not-exist")
        try await connection.createSymLink(path: linkPath, destination: target)
        #expect(try await connection.followLink(path: linkPath) == target)
    }

    @Test("makeLink accepts an absolute target") func makeLinkAcceptsAbsoluteTarget() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let linkPath = uniquePath("abs-link")
        defer { try? await connection.deleteFile(path: linkPath) }

        try await connection.createSymLink(path: linkPath, destination: "testdir/hello.txt", isAbsolute: true)
        let target = try await connection.followLink(path: linkPath)
        #expect(target.hasSuffix("testdir\\hello.txt") || target.hasSuffix("testdir/hello.txt"))
    }

    @Test("makeLink fails when the parent directory does not exist") func makeLinkFailsWithoutParent() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let linkPath = "\(uniquePath("missing-parent"))/link"
        await #expect(throws: SMBError.self) {
            try await connection.createSymLink(path: linkPath, destination: "anything")
        }
        #expect(try await connection.itemExists(path: linkPath) == .false)
    }

    @Test("stat reports attributes and no reparse tag for a regular file") func statRegularFileAttributes(
    ) async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let stat = try await connection.stat(path: TestContent.helloPath)
        #expect(stat.type == .file)
        #expect(!stat.attributes.contains(.directory))
        #expect(!stat.attributes.contains(.reparsePoint))
        #expect(stat.reparseTag == nil)
    }

    @Test("stat reports the directory attribute") func statDirectoryAttributes() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let stat = try await connection.stat(path: TestContent.subdirPath)
        #expect(stat.type == .directory)
        #expect(stat.attributes.contains(.directory))
        #expect(stat.reparseTag == nil)
    }

    @Test("makeLink rejects a destination too long for a reparse buffer")
    func makeLinkRejectsOverlongDestination() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let linkPath = uniquePath("long-link")
        defer { try? await connection.deleteFile(path: linkPath) }

        // 17,000 UTF-16 code units, stored twice (substitute and print name), overflow the 16-bit reparse data length.
        let destination = String(repeating: "a", count: 17000)
        await #expect(throws: SMBError.self) {
            try await connection.createSymLink(path: linkPath, destination: destination)
        }
    }

    @Test("changeDate preserves file attributes") func changeDatePreservesFileAttributes() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let path = uniquePath("dates") + ".txt"
        defer { try? await connection.deleteFile(path: path) }

        try await connection.dumpToFile(Data("visible file".utf8), path: path)
        let before = try await connection.attributes(path: path)

        try await connection.changeDate(path: path, creation: Date(timeIntervalSince1970: 1_704_067_200))

        let after = try await connection.attributes(path: path)
        #expect(after == before)
        #expect(!after.contains(.hidden))
        #expect(!after.contains(.system))
        #expect(!after.contains(.temporary))
        #expect(!after.contains(.offline))
    }

    @Test("changeDate with all timestamps preserves file attributes")
    func changeDateAllTimestampsPreserveAttributes() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let path = uniquePath("dates_all") + ".txt"
        defer { try? await connection.deleteFile(path: path) }

        try await connection.dumpToFile(Data("all timestamps".utf8), path: path)
        let before = try await connection.attributes(path: path)

        let epoch = Date(timeIntervalSince1970: 1_704_067_200)
        try await connection.changeDate(
            path: path,
            creation: epoch,
            change: epoch.addingTimeInterval(60),
            write: epoch.addingTimeInterval(120),
            access: epoch.addingTimeInterval(180)
        )

        let after = try await connection.attributes(path: path)
        #expect(after == before)
        #expect(!after.contains(.hidden))
        #expect(!after.contains(.system))
        #expect(!after.contains(.offline))
    }

    @Test("changeDate on authenticated share preserves attributes")
    func changeDateAuthenticatedPreservesAttributes() async throws {
        let connection = try await SMBClient(
            SMBLocation(host: testServerHost),
            share: TestShare.private,
            credentials: .init(user: TestCredentials.user, password: TestCredentials.password)
        )
        defer { try? await connection.close() }

        let path = uniquePath("auth_dates") + ".txt"
        defer { try? await connection.deleteFile(path: path) }

        try await connection.dumpToFile(Data("authenticated file".utf8), path: path)
        let before = try await connection.attributes(path: path)

        try await connection.changeDate(path: path, creation: Date(timeIntervalSince1970: 1_704_067_200))

        let after = try await connection.attributes(path: path)
        #expect(after == before)
        #expect(!after.contains(SMBFileAttributes.hidden))
        #expect(!after.contains(SMBFileAttributes.system))
    }

    @Test("changeDate preserves archive attribute") func changeDatePreservesArchiveAttribute()
    async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let path = uniquePath("archive") + ".txt"
        defer { try? await connection.deleteFile(path: path) }

        try await connection.dumpToFile(Data("archive test".utf8), path: path)
        let before = try await connection.attributes(path: path)

        // Newly created files typically have the archive bit set
        try await connection.changeDate(path: path, creation: Date(timeIntervalSince1970: 1_704_067_200))

        let after = try await connection.attributes(path: path)
        #expect(after.contains(.archive) == before.contains(.archive))
        #expect(after == before)
    }

    @Test("file remains readable after changeDate") func fileRemainsReadableAfterChangeDate()
    async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let path = uniquePath("readback") + ".txt"
        defer { try? await connection.deleteFile(path: path) }

        let content = Data("still readable after date change".utf8)
        try await connection.dumpToFile(content, path: path)

        try await connection.changeDate(path: path, creation: Date(timeIntervalSince1970: 1_704_067_200))

        let readBack = try await connection.loadFile(path: path)
        #expect(readBack == content)

        let stat = try await connection.stat(path: path)
        #expect(stat.type == .file)
        #expect(stat.size == content.count)
    }

    @Test("read at offset returns the requested range without moving the file offset")
    func readAtOffsetLeavesFileOffset() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let file = try await connection.openFile([.read], path: TestContent.helloPath)
        defer { try? await file.close() }

        try await file.seek(offset: 2, from: .start)
        // Chunk size 2 forces multiple positional reads.
        let data = try await file.pread(upTo: 3, at: 7, transferChunkSize: 2)
        #expect(Array(data) == Array(TestContent.helloBytes[7 ..< 10]))
        #expect(try await file.seek(offset: 0, from: .current) == 2)

        let rest = try await file.read(upTo: 3)
        #expect(Array(rest) == Array(TestContent.helloBytes[2 ..< 5]))
    }

    @Test("read at offset stops at end of file") func readAtOffsetStopsAtEndOfFile() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let file = try await connection.openFile([.read], path: TestContent.helloPath)
        defer { try? await file.close() }

        let size = UInt64(TestContent.helloBytes.count)
        let tail = try await file.pread(upTo: 100, at: size - 3)
        #expect(Array(tail) == Array(TestContent.helloBytes.suffix(3)))
        #expect(try await file.pread(upTo: 100, at: size).isEmpty)
        #expect(try await file.pread(upTo: 100, at: size + 10).isEmpty)
        #expect(try await file.pread(upTo: 0, at: 0).isEmpty)
        #expect(try await file.pread(upTo: .max, at: 0) == Data(TestContent.helloBytes))
        #expect(try await file.pread(upTo: 100, at: 0, transferChunkSize: .max) == Data(TestContent.helloBytes))
    }

    @Test("seek counts forward from its origin, and goes back from the start")
    func seekOrigins() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let file = try await connection.openFile([.read], path: TestContent.helloPath)
        defer { try? await file.close() }

        let size = FileSize(TestContent.helloBytes.count)
        #expect(try await file.seek(offset: 3, from: .start) == 3)
        #expect(try await file.seek(offset: 2, from: .current) == 5)
        #expect(try await file.seek(offset: 0, from: .end) == size)
        #expect(try await file.seek(offset: 4, from: .end) == size + 4)

        let position = try await file.seek(offset: 0, from: .current)
        #expect(try await file.seek(offset: position - 7, from: .start) == size - 3)
        #expect(try await file.readAll() == Data(TestContent.helloBytes.suffix(3)))

        // The bridge seeks with a signed offset; a larger one fails and leaves the file where it was.
        await #expect(throws: SMBError.self) {
            try await file.seek(offset: .max, from: .start)
        }
        #expect(try await file.seek(offset: 0, from: .current) == size)
    }

    @Test("concurrent reads at offsets on one handle return their own ranges")
    func concurrentReadsAtOffsets() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let path = uniquePath("pread") + ".bin"
        defer { try? await connection.deleteFile(path: path) }

        let content = Data((0 ..< 64 * 1024).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try await connection.dumpToFile(content, path: path)

        let file = try await connection.openFile([.read], path: path)
        defer { try? await file.close() }

        let ranges = stride(from: 0, to: content.count, by: 4096).map { $0 ..< min($0 + 4096, content.count) }
        let results = try await withThrowingTaskGroup(of: (Range<Int>, Data).self) { group in
            for range in ranges {
                group.addTask {
                    let data = try await file.pread(
                        upTo: FileSize(range.count),
                        at: UInt64(range.lowerBound),
                        transferChunkSize: 1000
                    )
                    return (range, data)
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }

        #expect(results.count == ranges.count)
        for (range, data) in results {
            #expect(data == content[range])
        }
    }

    @Test("write at offset writes the range without moving the file offset, and past the end leaves zeros")
    func writeAtOffsetLeavesFileOffset() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let path = uniquePath("pwrite") + ".bin"
        defer { try? await connection.deleteFile(path: path) }

        let file = try await connection.openFile([.read, .write, .create, .truncate], path: path)
        defer { try? await file.close() }

        try await file.write(Data("0123456789".utf8))
        try await file.seek(offset: 2, from: .start)
        // Chunk size 2 forces multiple positional writes.
        #expect(try await file.pwrite(Data("abcde".utf8), at: 4, transferChunkSize: 2) == 5)
        #expect(try await file.seek(offset: 0, from: .current) == 2)
        #expect(try await file.pwrite(Data(), at: 100) == 0)
        #expect(try await file.pwrite(Data([9]), at: 12) == 1)

        #expect(try await file.pread(upTo: 100, at: 0) == Data("0123abcde9".utf8) + [0, 0, 9])
    }

    @Test("concurrent writes at offsets on one handle land in their own ranges")
    func concurrentWritesAtOffsets() async throws {
        let connection = try await publicFileConnection()
        defer { try? await connection.close() }

        let path = uniquePath("pwrite") + ".bin"
        defer { try? await connection.deleteFile(path: path) }

        let content = Data((0 ..< 64 * 1024).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let file = try await connection.openFile([.read, .write, .create, .truncate], path: path)
        defer { try? await file.close() }

        let ranges = stride(from: 0, to: content.count, by: 4096).map { $0 ..< min($0 + 4096, content.count) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for range in ranges {
                group.addTask {
                    try await file.pwrite(content[range], at: UInt64(range.lowerBound), transferChunkSize: 1000)
                }
            }
            try await group.waitForAll()
        }

        #expect(try await connection.loadFile(path: path) == content)
    }
}

private func publicFileConnection() async throws -> SMBClient {
    try await SMBClient(
        SMBLocation(host: testServerHost),
        share: TestShare.public
    )
}
