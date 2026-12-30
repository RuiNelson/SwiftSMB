@testable import SwiftSMB
import Foundation
import Testing

/// Operations on links that the server leaves to the client, as a Windows server does.
@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBLinksLeftToClientTests {
    private func withTree(_ body: (SMBClient, String) async throws -> Void) async throws {
        let client = try await windowsShareConnection(share: TestShare.links)
        defer { try? await client.close() }
        let tree = uniquePath("left-links")
        try await client.createDirectory(path: tree)
        try await client.createSymLink(path: "\(tree)/file", destination: "../top.txt", isDirectory: false)
        try await client.createSymLink(path: "\(tree)/directory", destination: "../target", isDirectory: false)
        defer { try? await client.delete(path: tree) }
        try await body(client, tree)
        #expect(try await client.loadFile(path: "top.txt") == Data("top".utf8))
        #expect(try await client.loadFile(path: "target/file.txt") == Data("linked".utf8))
    }

    @Test("a link has metadata of its own, and the items under it theirs")
    func stat() async throws {
        try await withTree { client, tree in
            let expected: [(path: String, type: SMBStat.NodeType?)] = [
                ("\(tree)/file", .link),
                ("\(tree)/directory", .link),
                ("directory-link", .link),
                ("directory-link/file.txt", .file),
                ("directory-link/missing", nil),
                ("outside-link", .link),
                ("loop-a", .link),
            ]
            for (path, type) in expected {
                let stat = try await client.stat(path: path)
                #expect(stat?.type == type, "\(path)")
            }
        }
    }

    @Test("a link is not a regular file to compare")
    func compareFiles() async throws {
        try await withTree { client, tree in
            let target = try await client.compareFiles("top.txt", "top.txt")
            let linkFirst = try await client.compareFiles("\(tree)/file", "top.txt")
            let linkSecond = try await client.compareFiles("top.txt", "\(tree)/file")
            #expect(target)
            #expect(!linkFirst)
            #expect(!linkSecond)
        }
    }

    @Test("a link is renamed itself")
    func rename() async throws {
        try await withTree { client, tree in
            // One that the server made: Samba turns those that clients make into empty files when it renames them.
            try await client.rename(from: "movable-link", to: "\(tree)/moved")
            let target = try await client.followLink(path: "\(tree)/moved")
            try await client.rename(from: "\(tree)/moved", to: "movable-link")
            #expect(target == "top.txt")
        }
    }

    @Test("a link is deleted itself")
    func delete() async throws {
        try await withTree { client, tree in
            try await client.delete(path: "\(tree)/file")
            #expect(try await client.listDirectory(path: tree).map(\.name) == ["directory"])
        }
    }

    @Test("a tree with links is deleted, and not what they lead to")
    func deleteTree() async throws {
        try await withTree { client, tree in
            try await client.delete(path: tree)
            #expect(try await client.stat(path: tree)?.type == nil)
        }
    }

    @Test("reads and listings go through a link")
    func readThroughLinks() async throws {
        try await withTree { client, tree in
            #expect(try await client.listDirectory(path: "directory-link").map(\.name).contains("file.txt"))
            #expect(try await client.listDirectory(path: "directory-link", matching: "*.txt").count == 1)
            #expect(try await client.attributes(path: "directory-link").contains(.directory))
            try await client.copyFile(from: "\(tree)/file", to: "\(tree)/copy")
            #expect(try await client.loadFile(path: "\(tree)/copy") == Data("top".utf8))
            let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: local) }
            try await client.download(from: "\(tree)/file", to: local)
            #expect(try Data(contentsOf: local) == Data("top".utf8))
        }
    }

    @Test("changes go through a link to a directory")
    func changeThroughLinks() async throws {
        try await withTree { client, tree in
            let name = uniquePath("made")
            try await client.createDirectory(path: "directory-link/\(name)")
            #expect(try await client.stat(path: "target/\(name)")?.type == .directory)
            let file = "directory-link/\(name)/file"
            try await client.dumpToFile(Data(count: 10), path: file)
            try await client.truncateFile(path: file, toSize: 4)
            let date = Date(timeIntervalSince1970: 1_000_000)
            try await client.changeDate(path: file, modification: date)
            let stat = try await client.stat(path: "target/\(name)/file")
            #expect(stat?.size == 4)
            #expect(stat?.modificationTime.date == date)
            try await client.delete(path: "directory-link/\(name)")
            #expect(try await client.stat(path: "target/\(name)")?.type == nil)
        }
    }

    @Test("missing parents are created through a link to a directory")
    func makePathThroughLinks() async throws {
        try await withTree { client, _ in
            let name = uniquePath("made")
            let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: local) }
            try Data("uploaded".utf8).write(to: local)
            defer { try? await client.delete(path: "target/\(name)") }

            try await client.createDirectory(path: "directory-link/\(name)", makePath: true)
            #expect(try await client.stat(path: "target/\(name)")?.type == .directory)
            try await client.createDirectory(path: "directory-link/\(name)/a/b", makePath: true)
            #expect(try await client.stat(path: "target/\(name)/a/b")?.type == .directory)
            let file = "directory-link/\(name)/c/d/file"
            try await client.upload(from: local, to: file, atomic: false, makePath: true)
            #expect(try await client.loadFile(path: "target/\(name)/c/d/file") == Data("uploaded".utf8))
            #expect(try await client.stat(path: "directory-link")?.type == .link)
        }
    }

    @Test("parents are not created through a link to a file or to nothing")
    func makePathRefusesLinks() async throws {
        try await withTree { client, tree in
            try await client.createSymLink(path: "\(tree)/dangling", destination: "missing", isDirectory: false)
            let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: local) }
            try Data("uploaded".utf8).write(to: local)

            for link in ["file-link", "\(tree)/file", "\(tree)/dangling"] {
                for path in ["\(link)/a", "\(link)/a/b"] {
                    await #expect(throws: SMBFileTransferErrors.remotePathIsAFile(path: link), "\(path)") {
                        try await client.createDirectory(path: path, makePath: true)
                    }
                    await #expect(throws: SMBFileTransferErrors.remotePathIsAFile(path: link), "\(path)") {
                        try await client.upload(from: local, to: "\(path)/file", makePath: true)
                    }
                }
                #expect(try await client.stat(path: link)?.type == .link)
            }
            #expect(try await client.stat(path: "\(tree)/missing")?.type == nil)
        }
    }

    @Test("a directory is not created over a link, nor a file copied onto what it is a link to")
    func refusesLinks() async throws {
        try await withTree { client, tree in
            let link = "directory-link"
            await #expect(throws: SMBFileTransferErrors.remotePathIsAFile(path: link)) {
                try await client.createDirectory(path: link)
            }
            await #expect(throws: SMBError.invalidArgument(
                .sourceAndDestinationAreTheSameFile,
                operation: "SMBClient.copyFile"
            )) {
                try await client.copyFile(from: "\(tree)/file", to: "top.txt", overwrite: true)
            }
        }
    }
}
