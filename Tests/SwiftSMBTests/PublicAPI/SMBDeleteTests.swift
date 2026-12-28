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
}
