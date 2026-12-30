@testable import SwiftSMB
import Foundation
import Testing

@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBSnapshotIntegrationTests {
    private static let oldName = "@GMT-2026.01.02-03.04.05"
    private static let newName = "@GMT-2026.06.07-08.09.10"

    /// Runs `body` with a client of the share as it is, and one that reads the older snapshot.
    private func withSnapshot(_ body: (_ client: SMBClient, _ past: SMBClient) async throws -> Void) async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let past = try await client.fork(at: #require(SMBSnapshot(Self.oldName)))
        defer { try? await past.close() }
        try await body(client, past)
    }

    @Test("the snapshots of a share are listed, the newest first")
    func listsSnapshots() async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        #expect(try await client.snapshots().map(\.description) == [Self.newName, Self.oldName])
    }

    @Test("a list that does not fit the first reply is asked for again", arguments: [16, 17, 64, 100])
    func longList(maximumLength: Int) async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let names = try await Bridge.snapshotNames(context: client.requireContext(), maximumLength: maximumLength)
        #expect(names.sorted() == [Self.oldName, Self.newName])
    }

    @Test("a share without snapshots has none, and stays usable")
    func withoutSnapshots() async throws {
        let client = try await SMBClient(SMBLocation(host: testServerHost), share: TestShare.public)
        defer { try? await client.close() }
        #expect(try await client.snapshots().isEmpty)
        #expect(try await client.stat(path: "testdir/hello.txt") != nil)
    }

    @Test("everything is read as it was")
    func readsThePast() async throws {
        try await withSnapshot { client, past in
            #expect(client.snapshot == nil)
            #expect(past.snapshot?.description == Self.oldName)

            let contents = Data("as of \(Self.oldName)".utf8)
            #expect(try await past.loadFile(path: "report.txt") == contents)
            let file = try await past.openFile(.read, path: "report.txt")
            #expect(try await file.readAll() == contents)
            #expect(try await file.stat.size == FileSize(contents.count))
            try await file.close()
            #expect(try await past.stat(path: "report.txt")?.size == FileSize(contents.count))
            #expect(try await past.followLink(path: "link.txt") == "report.txt")

            // A file that is gone, and one that was not there yet.
            #expect(try await past.loadFile(path: "Reports/deleted.txt") == Data("deleted since".utf8))
            #expect(try await past.listDirectory(path: "Reports").map(\.name) == ["deleted.txt"])
            #expect(try await past.listDirectory(path: "", recursive: true).map(\.path).contains("Reports/deleted.txt"))
            #expect(try await past.stat(path: ManyEntries.path) == nil)
            #expect(try await past.securityDescriptor(path: "report.txt").owner != nil)

            #expect(try await client.loadFile(path: "report.txt") == Data("as of now".utf8))
            #expect(try await client.stat(path: "Reports/deleted.txt") == nil)
        }
    }

    @Test("a fork of a client that reads a snapshot reads the same one, and can be sent to another")
    func forks() async throws {
        try await withSnapshot { _, past in
            let same = try await past.fork()
            defer { try? await same.close() }
            #expect(same.snapshot == past.snapshot)
            #expect(try await same.loadFile(path: "report.txt") == Data("as of \(Self.oldName)".utf8))

            let other = try await past.fork(at: #require(SMBSnapshot(Self.newName)))
            defer { try? await other.close() }
            #expect(try await other.loadFile(path: "report.txt") == Data("as of \(Self.newName)".utf8))
            #expect(try await other.stat(path: "Reports/deleted.txt") == nil)
        }
    }

    @Test("a snapshot that the server does not have is an error")
    func missingSnapshot() async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let snapshot = try #require(SMBSnapshot("@GMT-2020.01.01-00.00.00"))
        let error = await #expect(throws: SMBError.self) { try await client.fork(at: snapshot) }
        #expect(error?.isNotFound == true)
        #expect(!client.closed)
    }

    @Test("a client that reads a snapshot starts without the cache of the other")
    func cache() async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let cache = RecordingCache()
        client.attachCache(cache)
        let past = try await client.fork(at: #require(SMBSnapshot(Self.oldName)))
        defer { try? await past.close() }
        #expect(past.cache == nil)
        _ = try await past.loadFile(path: "report.txt")
        #expect(await cache.events == [])

        // With one of its own, it caches what it reads.
        past.attachCache(SMBReferenceCache(configuration: .init()))
        for _ in 0 ..< 2 {
            #expect(try await past.loadFile(path: "report.txt") == Data("as of \(Self.oldName)".utf8))
        }
    }

    /// Runs `body` with a file that is open for reading.
    private static func withOpenReport(
        _ client: SMBClient,
        _ body: (SMBFile) async throws -> some Any
    ) async throws {
        let file = try await client.openFile(.read, path: "report.txt")
        defer { try? await file.close() }
        _ = try await body(file)
    }

    /// The operations that change a share, each on something that the share has, or on something new.
    private static let changes: [(name: String, body: @Sendable (SMBClient, String) async throws -> Void)] = [
        ("dumpToFile", { try await $0.dumpToFile(Data("x".utf8), path: $1) }),
        ("dumpToFile over a file", { client, _ in try await client.dumpToFile(Data("x".utf8), path: "report.txt") }),
        ("openFile to write", { client, _ in _ = try await client.openFile(.write, path: "report.txt") }),
        ("openFile to create", { _ = try await $0.openFile([.read, .create], path: $1) }),
        (
            "openFile to truncate",
            { client, _ in _ = try await client.openFile([.read, .truncate], path: "report.txt") }
        ),
        ("open a stream", { client, _ in
            _ = try await client.openFile([.write, .create], path: "report.txt", stream: "note")
        }),
        ("createDirectory", { try await $0.createDirectory(path: $1) }),
        ("createDirectory with its parents", { try await $0.createDirectory(path: $1 + "/a/b", makePath: true) }),
        ("deleteFile", { client, _ in try await client.deleteFile(path: "report.txt") }),
        ("deleteDirectory", { client, _ in try await client.deleteDirectory(path: "Reports") }),
        ("delete", { client, _ in try await client.delete(path: "Reports") }),
        ("rename", { try await $0.rename(from: "report.txt", to: $1) }),
        ("rename over a file", { client, _ in
            try await client.rename(from: "Reports/deleted.txt", to: "report.txt", overwrite: true)
        }),
        ("truncateFile", { client, _ in try await client.truncateFile(path: "report.txt", toSize: 0) }),
        ("createSymLink", { try await $0.createSymLink(path: $1, destination: "report.txt", isDirectory: false) }),
        ("createHardLink", { try await $0.createHardLink(path: $1, existingPath: "report.txt") }),
        ("changeDate", { client, _ in try await client.changeDate(path: "report.txt", modification: Date()) }),
        ("changeAttributes", { client, _ in try await client.changeAttributes(path: "report.txt") { _ in .hidden } }),
        ("setSecurityDescriptor", { client, _ in
            let list = SMBSecurityDescriptor.AccessControlList(entries: [])
            try await client.setSecurityDescriptor(
                SMBSecurityDescriptor(discretionaryAccessControlList: list),
                path: "report.txt"
            )
        }),
        ("copyFile", { try await $0.copyFile(from: "report.txt", to: $1) }),
        ("copyFile over a file", { client, _ in
            try await client.copyFile(from: "Reports/deleted.txt", to: "report.txt", overwrite: true)
        }),
        ("upload", { client, path in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data("x".utf8).write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            try await client.upload(from: url, to: path)
        }),
        ("atomic upload over a file", { client, _ in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data("x".utf8).write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            try await client.upload(from: url, to: "report.txt", overwrite: true, atomic: true)
        }),
        // What the snapshot holds, or lacks, does not decide how these end.
        ("createDirectory that exists", { client, _ in try await client.createDirectory(path: "Reports") }),
        ("createDirectory over a file", { client, _ in try await client.createDirectory(path: "report.txt") }),
        ("delete what is missing", { try await $0.delete(path: $1) }),
        ("changeAttributes of what is missing", { try await $0.changeAttributes(path: $1) { _ in .hidden } }),
        ("dumpToFile of nothing", { client, _ in
            try await client.dumpToFile(Data(), path: "report.txt", flags: .read)
        }),
        ("createSymLink to a directory", { try await $0.createSymLink(path: $1, destination: "Reports") }),
        ("copyFile to a file that exists", { client, _ in
            try await client.copyFile(from: "Reports/deleted.txt", to: "report.txt")
        }),
        ("copyFile to a directory", { client, _ in try await client.copyFile(from: "report.txt", to: "Reports") }),
        ("copyFile onto itself", { client, _ in
            try await client.copyFile(from: "report.txt", to: "report.txt", overwrite: true)
        }),
        ("copyFile of what is missing", { try await $0.copyFile(from: $1, to: $1 + "-copy") }),
        ("upload to a file that exists", { client, _ in
            try await client.upload(from: InputStream(data: Data("x".utf8)), to: "report.txt") { _, _, _, _ in true }
        }),
        ("upload to a directory", { client, _ in
            try await client.upload(from: InputStream(data: Data()), to: "Reports") { _, _, _, _ in true }
        }),
        ("upload without a parent directory", { client, path in
            try await client.upload(
                from: InputStream(data: Data("x".utf8)),
                to: path + "/a",
                makePath: false
            ) { _, _, _, _ in true }
        }),
        ("resumed upload of a complete file", { client, _ in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data("as of \(oldName)".utf8).write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            try await client.upload(from: url, to: "report.txt", resume: true)
        }),
        ("write", { client, _ in try await withOpenReport(client) { try await $0.write(Data("x".utf8)) } }),
        ("write of nothing", { client, _ in try await withOpenReport(client) { try await $0.write(Data()) } }),
        ("pwrite", { client, _ in try await withOpenReport(client) { try await $0.pwrite(Data("x".utf8), at: 0) } }),
        ("pwrite of nothing", { client, _ in
            try await withOpenReport(client) { try await $0.pwrite(Data(), at: 0) }
        }),
        ("truncate", { client, _ in try await withOpenReport(client) { try await $0.truncate(toSize: 0) } }),
        ("setSparse", { client, _ in try await withOpenReport(client) { try await $0.setSparse(true) } }),
        ("zero", { client, _ in try await withOpenReport(client) { try await $0.zero(0 ..< 1) } }),
        ("watchDirectory", { client, _ in _ = try await client.watchDirectory(path: "") }),
    ]

    @Test("what would change a snapshot throws, and changes neither it nor the share", arguments: changes.map(\.name))
    func refusesChanges(name: String) async throws {
        let change = try #require(Self.changes.first { $0.name == name }).body
        try await withSnapshot { client, past in
            func state() async throws -> [String] {
                // Other tests write to the root of the share meanwhile, so only these stay as they are.
                var state: [String] = []
                for path in ["report.txt", "Reports", "Locked", ManyEntries.path] {
                    let stat = try #require(try await client.stat(path: path))
                    state.append("\(path) \(stat.size) \(stat.modificationTime) \(stat.changeTime) \(stat.attributes)")
                }
                try await state.append(String(decoding: client.loadFile(path: "report.txt"), as: UTF8.self))
                try await state.append("\(client.securityDescriptor(path: "report.txt"))")
                try await state.append("\(client.streams(path: "report.txt"))")
                return state
            }
            let before = try await state()
            let newPath = uniquePath("in-the-past")
            let error = await #expect(throws: SMBError.self) { try await change(past, newPath) }
            guard case .invalidArgument(.snapshotCannotChange, _) = error else {
                Issue.record("\(name) threw \(String(describing: error))")
                return
            }
            #expect(try await state() == before)
            #expect(try await client.stat(path: newPath) == nil)
            // The connection goes on.
            #expect(try await past.loadFile(path: "report.txt") == Data("as of \(Self.oldName)".utf8))
        }
    }
}
