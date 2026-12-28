@testable import SwiftSMB
import Foundation
import Testing

@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBDeleteTests {
    @Test("deleteFile leaves directories alone, and deleteDirectory files")
    func deletesOnlyItsOwnKind() async throws {
        let client = try await windowsShareConnection(share: TestShare.private)
        defer { try? await client.close() }
        let file = uniquePath("kind-file"), directory = uniquePath("kind-directory")
        try await client.dumpToFile(Data("precious".utf8), path: file)
        try await client.createDirectory(path: directory)

        let notADirectory = await #expect(throws: SMBError.self) { try await client.deleteDirectory(path: file) }
        #expect(notADirectory?.ntStatus == .notADirectory)
        let isADirectory = await #expect(throws: SMBError.self) { try await client.deleteFile(path: directory) }
        #expect(isADirectory?.ntStatus == .fileIsADirectory)
        #expect(try await client.loadFile(path: file) == Data("precious".utf8))
        #expect(try await client.stat(path: directory)?.type == .directory)

        try await client.dumpToFile(Data(), path: directory + "/child")
        let notEmpty = await #expect(throws: SMBError.self) { try await client.deleteDirectory(path: directory) }
        #expect(notEmpty?.ntStatus == .directoryNotEmpty)
        try await client.deleteFile(path: directory + "/child")

        try await client.deleteFile(path: file)
        try await client.deleteDirectory(path: directory)
        #expect(try await client.stat(path: file) == nil)
        #expect(try await client.stat(path: directory) == nil)
    }

    @Test(
        "deleteFile deletes a link to a directory, and not the directory",
        arguments: [TestShare.links, TestShare.private]
    )
    func deletesLinkToDirectory(share: String) async throws {
        let client = try await windowsShareConnection(share: share)
        defer { try? await client.close() }
        let target = uniquePath("link-target"), link = uniquePath("link")
        try await client.createDirectory(path: target)
        defer { try? await client.deleteDirectory(path: target) }
        try await client.createSymLink(path: link, destination: target, isDirectory: false)
        try await client.deleteFile(path: link)
        let names = try await client.listDirectory().map(\.name)
        #expect(names.contains(target))
        #expect(!names.contains(link))
    }

    @Test("a recursive delete does not go through a link that the server follows")
    func deleteStaysInTheTree() async throws {
        let client = try await windowsShareConnection(share: TestShare.private)
        defer { try? await client.close() }
        // The server does not let the link be deleted.
        let error = await #expect(throws: SMBError.self) { try await client.delete(path: "followed/tree") }
        #expect(error?.isAccessDenied == true)
        #expect(try await client.loadFile(path: "followed/target/keep.txt") == Data("keep".utf8))
    }

    @Test("a recursive listing enters links only when asked to, and none twice")
    func listingThroughLinks() async throws {
        let client = try await windowsShareConnection(share: TestShare.private)
        defer { try? await client.close() }
        func paths(_ path: String, followLinks: Bool) async throws -> [String] {
            try await client.listDirectory(path: path, recursive: true, followLinks: followLinks).map(\.path)
        }
        #expect(try await paths("followed/tree", followLinks: false) == ["followed/tree/link"])
        #expect(try await paths("followed/tree", followLinks: true) == [
            "followed/tree/link",
            "followed/tree/link/keep.txt",
        ])
        for followLinks in [false, true] {
            #expect(try await paths("followed/loop", followLinks: followLinks) == ["followed/loop/self"])
        }
    }

    @Test("a recursive listing goes on after a link that leads to a file, or nowhere")
    func listingWithOtherLinks() async throws {
        // Samba does not list the links of this share that clients did not make.
        let client = try await windowsShareConnection(share: TestShare.links)
        defer { try? await client.close() }
        let tree = uniquePath("listed-links")
        try await client.createDirectory(path: tree)
        defer { try? await client.delete(path: tree) }
        let targets = ["file": "../top.txt", "missing": "nothing", "outside": "../../elsewhere"]
        for (name, target) in targets {
            try await client.createSymLink(path: "\(tree)/\(name)", destination: target, isDirectory: false)
        }
        let entries = try await client.listDirectory(path: tree, recursive: true, followLinks: true)
        #expect(Set(entries.map(\.name)) == Set(targets.keys))
        #expect(entries.allSatisfy { $0.stat.type == .link })
    }
}
