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
            try await client.upload(from: local, to: "directory-link/\(name)/e/f/file", makePath: true)
            #expect(try await client.loadFile(path: "target/\(name)/e/f/file") == Data("uploaded".utf8))
            #expect(try await client.listDirectory(path: "target/\(name)/e/f").map(\.name) == ["file"])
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

    /// Runs `body` with a client and the name of a new directory in `target`, which `directory-link` leads to.
    private func withDirectoryBehindLink(_ body: (SMBClient, String) async throws -> Void) async throws {
        let client = try await windowsShareConnection(share: TestShare.links)
        defer { try? await client.close() }
        let name = uniquePath("behind")
        try await client.createDirectory(path: "target/\(name)")
        defer { try? await client.delete(path: "target/\(name)") }
        try await body(client, name)
    }

    @Test("an item is moved to a place behind a link, over another one only when asked to")
    func renameThroughLinks() async throws {
        try await withDirectoryBehindLink { client, name in
            let link = "directory-link/\(name)"
            try await client.dumpToFile(Data("first".utf8), path: "target/\(name)/old")
            try await client.rename(from: "target/\(name)/old", to: "\(link)/new")
            #expect(try await client.listDirectory(path: "target/\(name)").map(\.name) == ["new"])

            try await client.dumpToFile(Data("second".utf8), path: "\(link)/old")
            let error = await #expect(throws: SMBError.self) {
                try await client.rename(from: "\(link)/old", to: "\(link)/new")
            }
            #expect(error?.ntStatus == .objectNameCollision)
            #expect(try await client.loadFile(path: "target/\(name)/new") == Data("first".utf8))

            try await client.rename(from: "\(link)/old", to: "\(link)/new", overwrite: true)
            #expect(try await client.loadFile(path: "target/\(name)/new") == Data("second".utf8))
            #expect(try await client.listDirectory(path: "target/\(name)").map(\.name) == ["new"])
        }
    }

    @Test("links are created behind a link")
    func createLinksThroughLinks() async throws {
        try await withDirectoryBehindLink { client, name in
            let link = "directory-link/\(name)"
            try await client.createSymLink(path: "\(link)/symbolic", destination: "file", isDirectory: false)
            #expect(try await client.followLink(path: "target/\(name)/symbolic") == "file")

            try await client.dumpToFile(Data("shared".utf8), path: "target/\(name)/file")
            try await client.createHardLink(path: "\(link)/hard-1", existingPath: "target/\(name)/file")
            try await client.createHardLink(path: "target/\(name)/hard-2", existingPath: "\(link)/file")
            try await client.createHardLink(path: "\(link)/hard-3", existingPath: "\(link)/file")
            for index in 1 ... 3 {
                #expect(try await client.loadFile(path: "target/\(name)/hard-\(index)") == Data("shared".utf8))
            }
        }
    }

    @Test("a hard link to a link is one to the file it leads to")
    func hardLinkToLink() async throws {
        try await withDirectoryBehindLink { client, name in
            try await client.createHardLink(path: "target/\(name)/hard", existingPath: "file-link")
            let stat = try await client.stat(path: "target/\(name)/hard")
            #expect(stat?.type == .file)
            #expect(try await client.loadFile(path: "target/\(name)/hard") == Data("linked".utf8))
        }
    }

    @Test("files replace others behind a link", arguments: [false, true])
    func replaceThroughLinks(isOpen: Bool) async throws {
        try await withDirectoryBehindLink { client, name in
            let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: local) }
            try Data("uploaded".utf8).write(to: local)
            for file in ["upload", "copy"] {
                try await client.dumpToFile(Data("old".utf8), path: "target/\(name)/\(file)")
            }
            // An open file cannot be replaced, so the upload moves it to a backup first.
            let path = "directory-link/\(name)/upload"
            let context = try client.requireContext()
            let open = isOpen ? try await Bridge.open(context: context, path: path, sharing: .all) : nil
            try await client.upload(from: local, to: path, overwrite: true)
            if let open {
                try await Bridge.close(context: context, file: open)
            }
            try await client.copyFile(from: "top.txt", to: "directory-link/\(name)/copy", overwrite: true)
            #expect(try await client.loadFile(path: "target/\(name)/upload") == Data("uploaded".utf8))
            #expect(try await client.loadFile(path: "target/\(name)/copy") == Data("top".utf8))
            #expect(try await client.listDirectory(path: "target/\(name)").map(\.name).sorted() == ["copy", "upload"])
        }
    }

    @Test("nothing is put behind a link that leads nowhere, or in a missing directory")
    func refusesPlacesBehindLinks() async throws {
        try await withDirectoryBehindLink { client, name in
            let file = "target/\(name)/file"
            try await client.dumpToFile(Data("kept".utf8), path: file)
            let refusals: [(directory: String, status: SMBStatus)] = [
                ("directory-link/\(name)/missing", .objectPathNotFound),
                ("target/\(name)/missing", .objectPathNotFound),
                ("outside-link", .stoppedOnSymlink),
                ("loop-a", .stoppedOnSymlink),
            ]
            for (directory, status) in refusals {
                let renaming = await #expect(throws: SMBError.self, "\(directory)") {
                    try await client.rename(from: file, to: "\(directory)/new")
                }
                #expect(renaming?.ntStatus == status, "\(directory)")
                let hard = await #expect(throws: SMBError.self, "\(directory)") {
                    try await client.createHardLink(path: "\(directory)/new", existingPath: file)
                }
                #expect(hard?.ntStatus == status, "\(directory)")
                let symbolic = await #expect(throws: SMBError.self, "\(directory)") {
                    try await client.createSymLink(path: "\(directory)/new", destination: "file", isDirectory: false)
                }
                #expect(symbolic?.ntStatus == status, "\(directory)")
            }
            #expect(try await client.listDirectory(path: "target/\(name)").map(\.name) == ["file"])
        }
    }

    @Test("the target of a new link is a directory also when a link leads to it")
    func linkTargetIsDirectory() async throws {
        try await withTree { client, tree in
            let expected = [
                ("target", true),
                ("directory-link", true),
                ("directory-link/deep", true),
                ("file-link", false),
                ("chain-link", false),
                ("top.txt", false),
                ("missing", false),
                ("outside-link", false),
                ("loop-a", false),
            ]
            for (target, isDirectory) in expected {
                let answer = try await client.linkTargetIsDirectory(
                    target: "../\(target)",
                    linkPath: "\(tree)/new",
                    isAbsolute: false
                )
                #expect(answer == isDirectory, "\(target)")
            }
        }
    }

    @Test("a parent segment in the target of a new link leads out of where a link leads", arguments: [
        (link: "directory-link/new", target: "../target", isDirectory: true),
        (link: "directory-link/new", target: "deep", isDirectory: true),
        (link: "directory-link/new", target: "file.txt", isDirectory: false),
        (link: "directory-link/deep/new", target: "../deep", isDirectory: true),
        (link: "directory-link/deep/new", target: "../../target", isDirectory: true),
        (link: "directory-link/deep/new", target: "../../../target", isDirectory: false),
        (link: "target/deep/new", target: "../../directory-link/deep/../deep", isDirectory: true),
        (link: "new", target: "directory-link/../target", isDirectory: true),
        (link: "new", target: "directory-link/deep/../../target", isDirectory: true),
        (link: "new", target: "directory-link/deep/../file.txt", isDirectory: false),
        (link: "new", target: "directory-link/../missing", isDirectory: false),
        (link: "new", target: "missing/../target", isDirectory: false),
        (link: "new", target: "file-link/../deep", isDirectory: false),
        (link: "new", target: "outside-link/../target", isDirectory: false),
        (link: "new", target: "loop-a/../target", isDirectory: false),
        (link: "new", target: "/directory-link/../target", isDirectory: true),
    ])
    func linkTargetIsDirectoryAfterLinks(link: String, target: String, isDirectory: Bool) async throws {
        let client = try await windowsShareConnection(share: TestShare.links)
        defer { try? await client.close() }
        let answer = try await client.linkTargetIsDirectory(target: target, linkPath: link, isAbsolute: false)
        #expect(answer == isDirectory)
    }

    @Test("a directory behind a link is found, also without the normalized names of SMB 3.1.1", arguments: [
        SMBConfiguration.Dialect.smb3_02,
        .smb3_11,
    ])
    func realDirectoryPath(dialect: SMBConfiguration.Dialect) async throws {
        let client = try await SMBClient(
            SMBLocation(host: testServerHost),
            share: TestShare.links,
            credentials: SMBCredentials(user: TestCredentials.user, password: TestCredentials.password),
            configuration: SMBConfiguration(dialect: .exact(dialect))
        )
        defer { try? await client.close() }
        let context = try client.requireContext()
        for (path, expected) in [
            ("target/deep", "target/deep"),
            ("directory-link", "target"),
            ("directory-link/deep", "target/deep"),
        ] {
            #expect(try await Bridge.realDirectoryPath(context: context, path: path) == expected)
        }
        for path in ["directory-link/missing", "file-link", "top.txt", "outside-link", "loop-a"] {
            await #expect(throws: SMBError.self, "\(path)") {
                try await Bridge.realDirectoryPath(context: context, path: path)
            }
        }
        #expect(try await client.linkTargetIsDirectory(
            target: "../deep",
            linkPath: "directory-link/deep/new",
            isAbsolute: false
        ))
    }

    @Test("a parent segment leads out of where a link leads also when the server follows the link", arguments: [
        (link: "followed/tree/link/new", target: "../target", isDirectory: true),
        (link: "followed/tree/link/new", target: "../../followed", isDirectory: true),
        (link: "followed/tree/link/new", target: "../link", isDirectory: false),
        (link: "followed/tree/link/new", target: "keep.txt", isDirectory: false),
        (link: "followed/tree/link/new", target: "../tree/link/../target", isDirectory: true),
        (link: "new", target: "followed/tree/link/../target", isDirectory: true),
        (link: "new", target: "followed/tree/link", isDirectory: true),
        (link: "new", target: "followed/tree/../target", isDirectory: true),
    ])
    func linkTargetIsDirectoryAfterFollowedLinks(link: String, target: String, isDirectory: Bool) async throws {
        let client = try await windowsShareConnection(share: TestShare.private)
        defer { try? await client.close() }
        let answer = try await client.linkTargetIsDirectory(target: target, linkPath: link, isAbsolute: false)
        #expect(answer == isDirectory)
    }

    @Test("the server is asked for the target of a new link, not the cache")
    func linkTargetIsDirectoryWithStaleCache() async throws {
        try await withDirectoryBehindLink { client, name in
            let other = try await windowsShareConnection(share: TestShare.links)
            defer { try? await other.close() }
            let target = "target/\(name)/target"
            client.attachCache(
                SMBReferenceCache(configuration: .init(metadata: .answer(for: 600, includingMissing: true)))
            )
            #expect(try await client.stat(path: target)?.type == nil)
            try await other.createDirectory(path: target)
            #expect(try await client.stat(path: target)?.type == nil)
            #expect(try await client.linkTargetIsDirectory(target: "/\(target)", linkPath: "new", isAbsolute: false))
        }
    }
}
