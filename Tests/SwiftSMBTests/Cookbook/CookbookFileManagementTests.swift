import Foundation
import SwiftSMB
import Testing

@Suite(.tags(.integration), .serverConcurrencyLimit)
struct CookbookFileManagementTests {
    @Test("makeDirectory with makePath compiles and runs")
    func makeDirectoryWithMakePath() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let root = uniquePath("cookbook-makepath")
        defer { try? await connection.delete(path: root) }
        try await connection.createDirectory(path: root + "/one/two", makePath: true)
        try await connection.createDirectory(path: uniquePath("cookbook-backups"))
    }

    @Test("removeItem compiles and runs")
    func removeItem() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let file = uniquePath("cookbook-remove-file") + ".pdf"
        let dir = uniquePath("cookbook-remove-dir")
        defer {
            try? await connection.delete(path: dir)
        }
        try await connection.dumpToFile(Data("x".utf8), path: file)
        try await connection.delete(path: file)
        try await connection.createDirectory(path: dir + "/sub", makePath: true)
        try await connection.delete(path: dir)
    }

    @Test("removeDirectory compiles and runs")
    func removeDirectory() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let dir = uniquePath("cookbook-rmdir")
        try await connection.createDirectory(path: dir)
        try await connection.deleteDirectory(path: dir)
    }

    @Test("removeFile compiles and runs")
    func removeFile() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let file = uniquePath("cookbook-rm") + ".pdf"
        try await connection.dumpToFile(Data("x".utf8), path: file)
        try await connection.deleteFile(path: file)
    }

    @Test("move compiles and runs")
    func move() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let from = uniquePath("cookbook-move") + ".txt"
        let to = uniquePath("cookbook-moved") + ".txt"
        let folder = uniquePath("cookbook-move-folder")
        defer {
            try? await connection.deleteFile(path: from)
            try? await connection.deleteFile(path: to)
            try? await connection.delete(path: folder)
        }
        try await connection.dumpToFile(Data("x".utf8), path: from)
        try await connection.rename(from: from, to: to)
        try await connection.createDirectory(path: folder)
        try await connection.rename(from: to, to: folder + "/" + to)
    }

    @Test("compareFiles compiles and runs")
    func compareFiles() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let folder = uniquePath("cookbook-compare")
        defer { try? await connection.delete(path: folder) }
        let localURL = FileManager.default.temporaryDirectory.appendingPathComponent(uniquePath("cookbook-compare"))
        defer { try? FileManager.default.removeItem(at: localURL) }

        let content = Data((0 ..< 5000).map { UInt8(truncatingIfNeeded: $0) })
        try content.write(to: localURL)
        try await connection.createDirectory(path: folder)
        try await connection.dumpToFile(content, path: folder + "/vacation.jpg")
        try await connection.dumpToFile(content, path: folder + "/vacation_backup.jpg")

        let same = try await connection.compareFiles(folder + "/vacation.jpg", folder + "/vacation_backup.jpg")
        let uploaded = try await connection.compareFiles(local: localURL, remote: folder + "/vacation.jpg")
        let probablySame = try await connection.compareFiles(
            folder + "/vacation.jpg",
            folder + "/vacation_backup.jpg",
            minimumCoverage: 0.25
        )
        #expect(same && uploaded && probablySame)
    }

    @Test("statFile and statDirectory compile and run")
    func statFileAndDirectory() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        if let info = try await connection.stat(path: "report.pdf") {
            switch info.type {
            case .file:
                _ = "It's a file"
            case .directory:
                _ = "It's a directory"
            case .link:
                _ = "It's a symbolic link"
            default:
                _ = "It's something else"
            }
        }
        else {
            _ = "Nothing there"
        }
        #expect(try await connection.statFile(path: "report.pdf") != nil)
        #expect(try await connection.statDirectory(path: "report.pdf") == nil)
    }

    @Test("stat compiles and runs")
    func stat() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let info = try #require(try await connection.stat(path: "report.pdf"))
        _ = info.size
        _ = info.modificationTime
        _ = info.creationTime
        if info.type == .directory {
            _ = "It's a directory"
        }
    }

    @Test("truncateFile compiles and runs")
    func truncateFile() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let remote = uniquePath("cookbook-truncate") + ".txt"
        defer { try? await connection.deleteFile(path: remote) }
        try await connection.dumpToFile(Data("1234567890".utf8), path: remote)
        try await connection.truncateFile(path: remote, toSize: 0)
    }

    @Test("readLink compiles and runs")
    func readLink() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let target = try await connection.followLink(path: "shortcuts/projects")
        _ = target
    }

    @Test("makeLink compiles and runs")
    func makeLink() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let linkPath = uniquePath("cookbook-link")
        defer { try? await connection.deleteFile(path: linkPath) }
        try await connection.createSymLink(path: linkPath, destination: "hello.txt")
        let target = try await connection.followLink(path: linkPath)
        #expect(target == "hello.txt")
    }

    @Test("makeLink with nested path compiles and runs")
    func makeLinkNestedPath() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let dirPath = uniquePath("cookbook-nested-dir")
        let linkPath = "\(dirPath)/nested_link"
        defer {
            try? await connection.deleteFile(path: linkPath)
            try? await connection.deleteDirectory(path: dirPath)
        }
        try await connection.createDirectory(path: dirPath)
        try await connection.createSymLink(path: linkPath, destination: "greeting.txt")
        let target = try await connection.followLink(path: linkPath)
        #expect(target == "greeting.txt")
    }

    @Test("makeHardLink compiles and runs")
    func makeHardLink() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let targetPath = uniquePath("cookbook-hardlink-target")
        let linkPath = uniquePath("cookbook-hardlink")
        defer {
            try? await connection.deleteFile(path: linkPath)
            try? await connection.deleteFile(path: targetPath)
        }

        try await connection.dumpToFile(Data("hard link content".utf8), path: targetPath)
        try await connection.createHardLink(path: linkPath, existingPath: targetPath)

        let targetStat = try #require(try await connection.stat(path: targetPath))
        let linkStat = try #require(try await connection.stat(path: linkPath))
        #expect(targetStat.inode == linkStat.inode)
        #expect(targetStat.linkCount >= 2)
        #expect(linkStat.linkCount >= 2)
    }

    @Test("reading and extending an access-control list compiles and runs")
    func accessControl() async throws {
        let connection = try await windowsShareConnection()
        defer { try? await connection.close() }
        let path = uniquePath("cookbook-access") + ".pdf"
        try await connection.dumpToFile(Data("x".utf8), path: path)
        defer { try? await connection.deleteFile(path: path) }

        let descriptor = try await connection.securityDescriptor(path: path)
        for entry in descriptor.discretionaryAccessControlList?.entries ?? [] where entry.kind == .allowed {
            _ = "\(entry.trustee) can write: \(entry.accessMask.contains(.writeData))"
        }

        let list = try #require(try await connection.securityDescriptor(path: path).discretionaryAccessControlList)
        let readers = SMBSecurityDescriptor.AccessControlEntry(
            kind: .allowed,
            accessMask: [.readData, .readAttributes, .readControl],
            trustee: .everyone
        )
        let firstInherited = list.entries.firstIndex { $0.flags.contains(.inherited) } ?? list.entries.endIndex
        var entries = list.entries
        entries.insert(readers, at: firstInherited)

        let extended = SMBSecurityDescriptor.AccessControlList(
            revision: list.revision,
            entries: entries,
            isProtected: list.isProtected,
            isAutoInherited: list.isAutoInherited
        )
        try await connection.setSecurityDescriptor(
            SMBSecurityDescriptor(discretionaryAccessControlList: extended),
            path: path
        )
        #expect(try await connection.securityDescriptor(path: path).discretionaryAccessControlList == extended)

        let rights = try await connection.accessRights(path: path)
        #expect(rights.contains(.writeData))
    }

    @Test("restoring a file from a snapshot compiles and runs")
    func snapshots() async throws {
        let connection = try await windowsShareConnection()
        defer { try? await connection.close() }
        let restored = uniquePath("report (restored)") + ".txt"
        defer { try? await connection.deleteFile(path: restored) }

        let snapshots = try await connection.snapshots()
        let snapshot = try #require(snapshots.first)
        _ = "The share as it was on \(snapshot.date)"

        let past = try await connection.fork(at: snapshot)
        defer { try? await past.close() }
        for entry in try await past.listDirectory(path: "") {
            _ = entry.name
        }
        let report = try await past.loadFile(path: "report.txt")
        try await connection.dumpToFile(report, path: restored)
        #expect(try await connection.loadFile(path: restored) == Data("as of \(snapshot)".utf8))
    }

    @Test("canonicalPath compiles and runs")
    func canonicalPath() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let path = try await connection.canonicalPath(path: "ANNA/INBOX")
        #expect(path == "Anna/Inbox")
    }

    @Test("statFilesystem compiles and runs")
    func filesystemStat() async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }
        let fs = try await connection.filesystemStat()
        _ = fs.totalBytes
        _ = fs.freeBytes
        _ = fs.availableBytes
        #expect(fs.maximumNameLength == 255)
        #expect(fs.volumeName == "Documents")
        #expect(fs.filesystemName != nil)
        _ = fs.flags.contains(.sparseFiles)
    }
}
