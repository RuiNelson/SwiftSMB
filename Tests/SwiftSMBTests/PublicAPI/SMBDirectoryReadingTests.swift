@testable import SwiftSMB
import Foundation
import Testing

/// Directories read in parts, and the metadata of their entries.
@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBDirectoryReadingTests {
    private static let allNames = Set((1 ... ManyEntries.count).map(ManyEntries.name))

    // MARK: Large directories

    @Test("a directory that takes several requests is listed whole", arguments: [
        SMBConfiguration(dialect: .exact(.smb2_02)),
        SMBConfiguration(dialect: .exact(.smb2_10)),
        SMBConfiguration(dialect: .exact(.smb3_11)),
        SMBConfiguration(dialect: .exact(.smb3_11), encryption: .required),
    ])
    func listsLargeDirectory(configuration: SMBConfiguration) async throws {
        let client = try await SMBClient(
            SMBLocation(host: testServerHost),
            share: TestShare.windows,
            credentials: SMBCredentials(user: TestCredentials.user, password: TestCredentials.password),
            configuration: configuration
        )
        defer { try? await client.close() }
        let entries = try await client.listDirectory(path: ManyEntries.path)
        #expect(entries.count == ManyEntries.count)
        #expect(Set(entries.map(\.name)) == Self.allNames)
    }

    @Test("the first entries of a large directory come before the last ones were read")
    func startsEarly() async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let directory = try await client.openDirectory(path: ManyEntries.path)
        #expect(try await directory.readNext() != nil)
        let (count, isAtEnd) = try directory.requireHandle().withState { ($0.entries.count, $0.isAtEnd) }
        #expect(count < ManyEntries.count / 10)
        #expect(!isAtEnd)
        // Giving up half-way leaves nothing behind.
        await directory.close()
        #expect(directory.closed)
        #expect(try await client.stat(path: ManyEntries.path) != nil)
    }

    @Test("a small directory is read whole when it is opened")
    func smallDirectory() async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let directory = try await client.openDirectory(path: "Reports")
        #expect(try directory.requireHandle().withState { $0.isAtEnd })
        #expect(try await directory.readAll().map(\.name).sorted() == [".", ".."])
        await directory.close()
    }

    @Test("a position is the same wherever it is reached from, also past what was read")
    func positions() async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let directory = try await client.openDirectory(path: ManyEntries.path)
        let all = try await directory.readAll()
        #expect(all.count == ManyEntries.count + 2)
        #expect(try await directory.tell() == all.count)
        #expect(try await directory.readNext() == nil)

        let other = try await client.openDirectory(path: ManyEntries.path)
        // Two pages of 64 KiB hold some 700 entries.
        for location in [5000, 10, all.count - 1, 0] {
            try await other.seek(to: location)
            #expect(try await other.tell() == location)
            #expect(try await other.readNext() == all[location])
        }
        try await other.seek(to: all.count + 100)
        #expect(try await other.tell() == all.count)
        #expect(try await other.readNext() == nil)
        try await other.rewind()
        #expect(try await other.readNext() == all[0])
        await other.close()
        await directory.close()
    }

    @Test("tasks that read one directory together get each entry once")
    func concurrentReaders() async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let directory = try await client.openDirectory(path: ManyEntries.path)
        let names = try await withThrowingTaskGroup(of: [String].self) { group in
            for _ in 0 ..< 8 {
                group.addTask {
                    var names: [String] = []
                    while let entry = try await directory.readNext() {
                        names.append(entry.name)
                    }
                    return names
                }
            }
            return try await group.reduce(into: []) { $0 += $1 }
        }
        #expect(names.count == ManyEntries.count + 2)
        #expect(Set(names) == Self.allNames.union([".", ".."]))
        await directory.close()
    }

    @Test("a cancelled task stops reading, and the directory can go on")
    func cancellation() async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let directory = try await client.openDirectory(path: ManyEntries.path)
        let reader = Task {
            while !Task.isCancelled {
                await Task.yield()
            }
            return try await directory.readAll()
        }
        reader.cancel()
        await #expect(throws: CancellationError.self) { try await reader.value }
        #expect(try await directory.readAll().count == ManyEntries.count + 2)
        await directory.close()
    }

    @Test("a file is not a directory, and the connection stays usable")
    func notADirectory() async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let error = await #expect(throws: SMBError.self) { try await client.openDirectory(path: "report.txt") }
        #expect(error?.ntStatus == .notADirectory)
        let missing = await #expect(throws: SMBError.self) { try await client.listDirectory(path: uniquePath()) }
        #expect(missing?.isNotFound == true)
        #expect(try await client.listDirectory(path: "Reports").isEmpty)
    }

    // MARK: Patterns

    @Test("only the entries whose names match a pattern are listed", arguments: [
        ("entry-0001? *", 10 ... 19),
        ("ENTRY-00042*", 42 ... 42),
        // More than fit the first pages.
        ("entry-1*", 10000 ... 12000),
        ("*.txt", 1 ... ManyEntries.count),
    ])
    func patterns(pattern: String, expected: ClosedRange<Int>) async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let entries = try await client.listDirectory(path: ManyEntries.path, matching: pattern)
        #expect(entries.count == expected.count)
        #expect(Set(entries.map(\.name)) == Set(expected.map(ManyEntries.name)))
        #expect(entries.first?.path == entries.first.map { "\(ManyEntries.path)/\($0.name)" })
    }

    @Test("a pattern that no name matches lists nothing, whatever the directory has", arguments: [
        "Many",
        "Reports",
        "",
    ])
    func noMatch(path: String) async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        #expect(try await client.listDirectory(path: path, matching: "*.nothing").isEmpty)
        let directory = try await client.openDirectory(path: path, matching: "*.nothing")
        #expect(try directory.requireHandle().withState { $0.isAtEnd })
        #expect(try await directory.readNext() == nil)
        await directory.close()
    }

    @Test("a pattern lists directories too, and an open directory reads what matches it")
    func patternOfDirectory() async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        #expect(try await client.listDirectory(matching: "re*").map(\.name).sorted() == ["Reports", "report.txt"])
        #expect(try await client.listDirectory(matching: "report?").map(\.name) == ["Reports"])

        let directory = try await client.openDirectory(path: ManyEntries.path, matching: "*-0000?*")
        var names: [String] = []
        for try await entry in directory {
            names.append(entry.name)
        }
        #expect(names.sorted() == (1 ... 9).map(ManyEntries.name))
        await directory.close()
    }

    @Test("the cache has no part in a listing by pattern")
    func patternAndCache() async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let cache = RecordingCache()
        client.attachCache(cache)
        #expect(try await client.listDirectory(matching: "report.txt").count == 1)
        #expect(await cache.events == [])
        #expect(await cache.requestCalls == [])
    }

    // MARK: Dates

    @Test("dates come with all the digits of the server, the same ones everywhere")
    func exactDates() async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let root = uniquePath("dates")
        try await client.createDirectory(path: root)
        defer { try? await client.delete(path: root) }
        let path = "\(root)/file"

        // The dates that the server gives. Nothing says which digits they have: the clock for files on
        // Linux advances about a millisecond at a time, so those of one moment share the last ones, at times zeros.
        let created = try await client.openFile([.read, .write, .create], path: path)
        try await created.write(Data([1]))
        let whileWriting = try await created.stat
        try await created.close()
        #expect(try await statEverywhere(client, path: path, in: root).creationTime == whileWriting.creationTime)

        // Dates with known digits. A `Date` this close to the start of 2001 is exact to less than a nanosecond.
        func date(_ fraction: Double) -> Date {
            Date(timeIntervalSinceReferenceDate: 1_000_000 + fraction)
        }
        func timestamp(_ nanoseconds: UInt64) -> SMBStat.Timestamp {
            SMBStat.Timestamp(seconds: 979_307_200, nanoseconds: nanoseconds)
        }
        try await client.changeDate(
            path: path,
            creation: date(0.1234567),
            modification: date(0.2345678),
            access: date(0.3456789)
        )
        // The change time stays the one of the server, so `StatDecodingTests` checks its digits.
        let stat = try await statEverywhere(client, path: path, in: root)
        #expect(stat.creationTime == timestamp(123_456_700))
        #expect(stat.modificationTime == timestamp(234_567_800))
        #expect(stat.accessTime == timestamp(345_678_900))
    }

    /// Returns the metadata of a file by its path, after checking that its handle and the listing of its directory give
    /// the same dates.
    private func statEverywhere(_ client: SMBClient, path: String, in directory: String) async throws -> SMBStat {
        let byPath = try #require(try await client.stat(path: path))
        let file = try await client.openFile(.read, path: path)
        let byHandle = try await file.stat
        try await file.close()
        let listed = try #require(try await client.listDirectory(path: directory).first { $0.path == path }).stat
        for stat in [byHandle, listed] {
            #expect(stat.creationTime == byPath.creationTime)
            #expect(stat.modificationTime == byPath.modificationTime)
            #expect(stat.accessTime == byPath.accessTime)
            #expect(stat.changeTime == byPath.changeTime)
        }
        return byPath
    }

    @Test("a date is set as exactly as the server keeps it")
    func setsExactDates() async throws {
        let client = try await windowsShareConnection()
        defer { try? await client.close() }
        let path = uniquePath("set-dates")
        try await client.dumpToFile(Data(), path: path)
        defer { try? await client.deleteFile(path: path) }

        let modification = Date(timeIntervalSinceReferenceDate: 725_760_000.1234567)
        let creation = Date(timeIntervalSince1970: -315_619_199.5)
        let before = try #require(try await client.stat(path: path))
        try await client.changeDate(path: path, creation: creation, modification: modification)
        let stat = try #require(try await client.stat(path: path))
        #expect(stat.modificationTime.seconds == 1_704_067_200)
        // A `Date` of this century counts in steps of 119 ns.
        #expect(abs(Int64(stat.modificationTime.nanoseconds) - 123_456_700) <= 100)
        #expect(stat.creationTime == SMBStat.Timestamp(seconds: -315_619_200, nanoseconds: 500_000_000))
        #expect(stat.accessTime == before.accessTime)
        #expect(stat.attributes == before.attributes)
    }
}
