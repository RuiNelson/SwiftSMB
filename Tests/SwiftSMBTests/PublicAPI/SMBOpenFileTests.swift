import Foundation
import SwiftSMB
import Testing

/// What ``SMBClient/openFile(_:path:stream:sharing:opLock:)`` opens, and what it lets others do meanwhile.
@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBOpenFileTests {
    /// Runs `body` with a new file that says "contents", through two clients.
    private func withFile(_ body: (_ client: SMBClient, _ other: SMBClient, _ path: String) async throws -> Void)
    async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let other = try await client.fork()
        defer { try? await other.close() }
        let path = uniquePath("open") + ".txt"
        try await client.dumpToFile(Data("contents".utf8), path: path)
        defer { try? await client.delete(path: path) }
        try await body(client, other, path)
    }

    // MARK: Sharing

    @Test("others may read and write an open file by default, but not rename or delete it")
    func defaultSharing() async throws {
        try await withFile { client, other, path in
            let file = try await client.openFile([.read, .write], path: path)
            try await other.openFile([.read, .write], path: path).close()
            let rename = await #expect(throws: SMBError.self) { try await other.rename(from: path, to: path + ".new") }
            #expect(rename?.ntStatus == .sharingViolation)
            let delete = await #expect(throws: SMBError.self) { try await other.deleteFile(path: path) }
            #expect(delete?.ntStatus == .sharingViolation)
            try await file.close()
        }
    }

    @Test("others may do no more with an open file than it shares")
    func restrictedSharing() async throws {
        try await withFile { client, other, path in
            let exclusive = try await client.openFile(.read, path: path, sharing: [])
            for flags: SMBFile.OpenFlags in [.read, .write] {
                let error = await #expect(throws: SMBError.self) { try await other.openFile(flags, path: path) }
                #expect(error?.ntStatus == .sharingViolation)
            }
            try await exclusive.close()

            let readable = try await client.openFile(.read, path: path, sharing: .read)
            try await other.openFile(.read, path: path).close()
            await #expect(throws: SMBError.self) { try await other.openFile(.write, path: path) }
            // It works both ways: the file is already open for reading.
            await #expect(throws: SMBError.self) { try await other.openFile(.write, path: path, sharing: .write) }
            try await readable.close()
        }
    }

    @Test("a file that shares it can be renamed while it is open")
    func renameWhileOpen() async throws {
        try await withFile { client, other, path in
            let file = try await client.openFile(.read, path: path, sharing: [.read, .write, .delete])
            try await other.rename(from: path, to: path + ".new")
            defer { try? await client.deleteFile(path: path + ".new") }
            #expect(try await file.readAll() == Data("contents".utf8))
            try await file.close()
            #expect(try await client.stat(path: path) == nil)
        }
    }

    @Test("a file that shares it can be deleted while it is open, and is gone once it closes")
    func deleteWhileOpen() async throws {
        try await withFile { client, other, path in
            let file = try await client.openFile(.read, path: path, sharing: [.read, .write, .delete])
            try await other.deleteFile(path: path)
            #expect(try await file.readAll() == Data("contents".utf8))
            try await file.close()
            #expect(try await client.stat(path: path) == nil)
        }
    }

    // MARK: Streams

    @Test("a stream is kept beside the contents of its file")
    func stream() async throws {
        try await withFile { client, _, path in
            #expect(try await client.streams(path: path).isEmpty)

            let note = try await client.openFile([.read, .write, .create], path: path, stream: "Nota 📷")
            #expect(note.path == path)
            #expect(note.stream == "Nota 📷")
            try await note.write(Data("a longer note".utf8))
            #expect(try await note.stat.size == 13)
            try await note.close()
            #expect(try await client.streams(path: path) == [SMBFile.NamedStream(name: "Nota 📷", size: 13)])

            // The contents stay as they were, and are not the note.
            #expect(try await client.loadFile(path: path) == Data("contents".utf8))
            let file = try await client.openFile(.read, path: path)
            #expect(file.stream == nil)
            try await file.close()

            let reopened = try await client.openFile(.read, path: path, stream: "Nota 📷")
            #expect(try await reopened.readAll() == Data("a longer note".utf8))
            try await reopened.close()

            try await client.openFile([.write, .truncate], path: path, stream: "Nota 📷").close()
            #expect(try await client.streams(path: path) == [SMBFile.NamedStream(name: "Nota 📷", size: 0)])
            #expect(try await client.stat(path: path)?.size == 8)
        }
    }

    @Test("creating a stream creates its file")
    func streamOfMissingFile() async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let path = uniquePath("stream-only")
        let missing = await #expect(throws: SMBError.self) {
            try await client.openFile(.read, path: path, stream: "note")
        }
        #expect(missing?.isNotFound == true)

        try await client.openFile([.write, .create], path: path, stream: "note").close()
        defer { try? await client.deleteFile(path: path) }
        #expect(try await client.stat(path: path)?.size == 0)
        #expect(try await client.streams(path: path).map(\.name) == ["note"])
    }

    @Test("a directory can have streams")
    func streamOfDirectory() async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let path = uniquePath("stream-directory")
        try await client.createDirectory(path: path)
        defer { try? await client.deleteDirectory(path: path) }
        #expect(try await client.streams(path: path).isEmpty)
        let file = try await client.openFile([.write, .create], path: path, stream: "note")
        try await file.write(Data("about the directory".utf8))
        try await file.close()
        #expect(try await client.streams(path: path) == [SMBFile.NamedStream(name: "note", size: 19)])
    }

    @Test("a file system without streams has none to list, and opens none")
    func withoutStreams() async throws {
        let client = try await SMBClient(SMBLocation(host: testServerHost), share: TestShare.public)
        defer { try? await client.close() }
        #expect(try await !client.filesystemStat().flags.contains(.namedStreams))
        #expect(try await client.streams(path: "testdir/hello.txt").isEmpty)
        await #expect(throws: SMBError.self) {
            try await client.openFile([.write, .create], path: "testdir/hello.txt", stream: "note")
        }
    }

    @Test("a stream cannot name another file", arguments: ["", "a/b", "a\\b", "a:$DATA", "a\0"])
    func invalidStreamName(name: String) async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        await #expect(throws: SMBError.invalidArgument(.invalidStreamName(name), operation: "SMBClient.openFile")) {
            try await client.openFile(.read, path: "report.txt", stream: name)
        }
    }

    // MARK: Links

    @Test("links that the server leaves to the client are followed", arguments: [
        ("target/file.txt", "linked"),
        ("file-link", "linked"),
        ("directory-link/file.txt", "linked"),
        ("directory-link/deep/up-link", "top"),
        ("chain-link", "linked"),
    ])
    func followsLinks(path: String, contents: String) async throws {
        let client = try await windowsShareConnection(share: TestShare.links)
        defer { try? await client.close() }
        #expect(try await client.loadFile(path: path) == Data(contents.utf8))
        // Asking for an oplock or a lease keeps the link followed.
        for opLock: SMBFile.OpLock in [.levelII, .lease(.readCaching)] {
            let file = try await client.openFile(.read, path: path, opLock: opLock)
            #expect(try await file.readAll() == Data(contents.utf8))
            try await file.close()
        }
    }

    @Test("a link that leads out of the share, or to itself, is an error", arguments: [
        "outside-link",
        "absolute-link",
        "loop-a",
    ])
    func refusesLinks(path: String) async throws {
        let client = try await windowsShareConnection(share: TestShare.links)
        defer { try? await client.close() }
        let error = await #expect(throws: SMBError.self) { try await client.openFile(.read, path: path) }
        #expect(error?.ntStatus == .stoppedOnSymlink)
        #expect(try await client.loadFile(path: "top.txt") == Data("top".utf8))
    }

    @Test("a stream opened through a link is one of its target's")
    func streamThroughLink() async throws {
        let client = try await windowsShareConnection(share: TestShare.links)
        defer { try? await client.close() }
        let name = uniquePath("note")
        for path in ["file-link", "directory-link/file.txt"] {
            let file = try await client.openFile([.write, .create, .truncate], path: path, stream: name)
            try await file.write(Data(path.utf8))
            try await file.close()
            let read = try await client.openFile(.read, path: "target/file.txt", stream: name)
            #expect(try await read.readAll() == Data(path.utf8))
            try await read.close()
        }
        #expect(try await client.loadFile(path: "target/file.txt") == Data("linked".utf8))
    }
}
