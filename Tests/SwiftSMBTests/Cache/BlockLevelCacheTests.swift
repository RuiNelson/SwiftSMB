import Foundation
import SwiftSMB
import Testing

@Suite("Cache: reads, writes, and metadata", .tags(.integration), .serverConcurrencyLimit, .serialized)
struct BlockLevelCacheTests {
    static let payload = cachePayload(byteCount: 64 * 1024)

    @Test("opening a file for reading stats it for the cache; a write-only file is not stat'ed")
    func openStat() async throws {
        try await withCacheTestDirectory { connection, directory in
            let path = "\(directory)/file"
            try await makeRemoteFile(connection, path: path, contents: Self.payload.prefix(100))
            let cache = RecordingCache()
            connection.attachCache(cache)

            let reader = try await connection.openFile([.read], path: path)
            try await reader.close()
            let readWrite = try await connection.openFile([.read, .write], path: path)
            try await readWrite.close()
            let writer = try await connection.openFile([.write], path: path)
            try await writer.close()

            #expect(await cache.events == [
                .storeStat(path: path, size: 100),
                .storeStat(path: path, size: 100),
            ])
            #expect(await cache.requestContractViolations() == [])
        }
    }

    @Test("a miss reads from the server and hands the bytes to the cache")
    func miss() async throws {
        try await withCacheTestDirectory { connection, directory in
            let path = "\(directory)/file"
            try await makeRemoteFile(connection, path: path, contents: Self.payload)
            let cache = RecordingCache()
            connection.attachCache(cache)

            let file = try await connection.openFile([.read], path: path)
            let data = try await file.read(upTo: 1000)
            let offset = try await file.seek(offset: 0, from: .current)
            try await file.close()

            #expect(data == Self.payload.prefix(1000))
            #expect(offset == 1000)
            #expect(await cache.events.filter(\.isBlockEvent) == [
                .retrieveBlock(path: path, offset: 0, upTo: 1000),
                .storeBlock(path: path, offset: 0, data: Self.payload.prefix(1000), source: .download),
            ])
            #expect(await cache.requestContractViolations() == [])
        }
    }

    @Test("a full hit is served from the cache, cut to the size asked for, and the next read continues after it")
    func fullHit() async throws {
        let cached = Data(repeating: 0xAB, count: 32)

        try await withCacheTestDirectory { connection, directory in
            let path = "\(directory)/file"
            try await makeRemoteFile(connection, path: path, contents: Self.payload)
            let cache = RecordingCache()
            await cache.answerBlock(cached, path: path, offset: 0)
            connection.attachCache(cache)

            let file = try await connection.openFile([.read], path: path)
            let first = try await file.read(upTo: 16)
            let offsetAfterHit = try await file.seek(offset: 0, from: .current)
            let second = try await file.read(upTo: 16)
            try await file.close()

            #expect(first == cached.prefix(16))
            #expect(offsetAfterHit == 16)
            #expect(second == Self.payload[16 ..< 32])
            #expect(await cache.events.filter(\.isBlockEvent) == [
                .retrieveBlock(path: path, offset: 0, upTo: 16),
                .retrieveBlock(path: path, offset: 16, upTo: 16),
                .storeBlock(path: path, offset: 16, data: Self.payload[16 ..< 32], source: .download),
            ])
            #expect(await cache.requestContractViolations() == [])
        }
    }

    @Test("a partial hit reads the rest from the server and hands only those bytes to the cache")
    func partialHit() async throws {
        let cached = Data(repeating: 0xAB, count: 10)

        try await withCacheTestDirectory { connection, directory in
            let path = "\(directory)/file"
            try await makeRemoteFile(connection, path: path, contents: Self.payload)
            let cache = RecordingCache()
            await cache.answerBlock(cached, path: path, offset: 0)
            connection.attachCache(cache)

            let file = try await connection.openFile([.read], path: path)
            let data = try await file.read(upTo: 100, blockSize: 32)
            let offsetAfterRead = try await file.seek(offset: 0, from: .current)
            try await file.close()

            #expect(data == cached + Self.payload[10 ..< 100])
            #expect(offsetAfterRead == 100)
            #expect(await cache.events.filter(\.isBlockEvent) == [
                .retrieveBlock(path: path, offset: 0, upTo: 100),
                .storeBlock(path: path, offset: 10, data: Self.payload[10 ..< 100], source: .download),
            ])
            #expect(await cache.requestContractViolations() == [])
        }
    }

    @Test("reading to the end of the file asks the cache once and reads the rest in chunks")
    func readToEnd() async throws {
        let cached = Data(repeating: 0xCD, count: 100)

        try await withCacheTestDirectory { connection, directory in
            let path = "\(directory)/file"
            try await makeRemoteFile(connection, path: path, contents: Self.payload.prefix(5000))
            let cache = RecordingCache()
            await cache.answerBlock(cached, path: path, offset: 0)
            connection.attachCache(cache)

            let data = try await connection.loadFile(path: path, blockSize: 1024)

            #expect(data == cached + Self.payload[100 ..< 5000])
            #expect(await cache.events.filter(\.isBlockEvent) == [
                .retrieveBlock(path: path, offset: 0, upTo: FileSize(Int.max)),
                .storeBlock(path: path, offset: 100, data: Self.payload[100 ..< 5000], source: .download),
            ])
            #expect(await cache.requestContractViolations() == [])
        }
    }

    @Test("positional reads ask the cache at their offset and leave the file offset alone")
    func positionalReads() async throws {
        let cached = Data(repeating: 0xEF, count: 20)

        try await withCacheTestDirectory { connection, directory in
            let path = "\(directory)/file"
            try await makeRemoteFile(connection, path: path, contents: Self.payload.prefix(1000))
            let cache = RecordingCache()
            await cache.answerBlock(cached, path: path, offset: 500)
            connection.attachCache(cache)

            let file = try await connection.openFile([.read], path: path)
            try await file.seek(offset: 7, from: .start)
            let miss = try await file.pread(upTo: 50, at: 100)
            let hit = try await file.pread(upTo: 50, at: 500)
            let atEnd = try await file.pread(upTo: 50, at: 1000)
            let offset = try await file.seek(offset: 0, from: .current)
            try await file.close()

            #expect(miss == Self.payload[100 ..< 150])
            #expect(hit == cached + Self.payload[520 ..< 550])
            #expect(atEnd == nil)
            #expect(offset == 7)
            #expect(await cache.events.filter(\.isBlockEvent) == [
                .retrieveBlock(path: path, offset: 100, upTo: 50),
                .storeBlock(path: path, offset: 100, data: Self.payload[100 ..< 150], source: .download),
                .retrieveBlock(path: path, offset: 500, upTo: 50),
                .storeBlock(path: path, offset: 520, data: Self.payload[520 ..< 550], source: .download),
                .retrieveBlock(path: path, offset: 1000, upTo: 50),
            ])
            #expect(await cache.requestContractViolations() == [])
        }
    }

    @Test("a file not opened for reading never reads from the cache")
    func writeOnlySkipsCache() async throws {
        try await withCacheTestDirectory { connection, directory in
            let path = "\(directory)/file"
            try await makeRemoteFile(connection, path: path, contents: Self.payload.prefix(100))
            let cache = RecordingCache()
            await cache.answerBlock(Self.payload.prefix(100), path: path, offset: 0)
            connection.attachCache(cache)

            let file = try await connection.openFile([.write], path: path)
            await #expect(throws: (any Error).self) {
                _ = try await file.read(upTo: 10)
            }
            await #expect(throws: (any Error).self) {
                _ = try await file.pread(upTo: 10, at: 0)
            }
            try await file.close()

            #expect(await cache.events.filter(\.isBlockEvent).isEmpty)
        }
    }

    @Test("acknowledged writes go to the cache, and closing reports the file's final metadata")
    func writes() async throws {
        let first = Self.payload.prefix(1000)
        let second = Self.payload[1000 ..< 3000]
        let positional = Self.payload[3000 ..< 3100]

        try await withCacheTestDirectory { connection, directory in
            let path = "\(directory)/file"
            let cache = RecordingCache()
            connection.attachCache(cache)

            let file = try await connection.openFile([.write, .create, .truncate], path: path)
            try await file.write(first)
            try await file.write(second, blockSize: 700)
            try await file.pwrite(positional, at: 5000)
            try await file.close()

            let events = await cache.events
            #expect(events.filter(\.isBlockEvent) == [
                .storeBlock(path: path, offset: 0, data: first, source: .upload),
                .storeBlock(path: path, offset: 1000, data: second, source: .upload),
                .storeBlock(path: path, offset: 5000, data: positional, source: .upload),
            ])
            #expect(events.filter(\.isChange) == [.invalidate(path: path)])
            #expect(events.last == .storeStat(path: path, size: 5100))
            #expect(await cache.requestContractViolations() == [])
        }
    }

    @Test("writes to a file opened for appending report how much they appended; positional writes their bytes")
    func append() async throws {
        try await withCacheTestDirectory { connection, directory in
            let path = "\(directory)/file"
            try await makeRemoteFile(connection, path: path, contents: Self.payload.prefix(100))
            let cache = RecordingCache()
            connection.attachCache(cache)

            let file = try await connection.openFile([.write, .append], path: path)
            try await file.write(Data(repeating: 1, count: 50))
            try await file.pwrite(Data(repeating: 2, count: 5), at: 0)
            try await file.close()

            let events = await cache.events
            #expect(events.filter(\.isBlockEvent) == [
                .storeBlock(path: path, offset: 0, data: Data(repeating: 2, count: 5), source: .upload),
            ])
            #expect(events.filter(\.isChange) == [.didAppend(path: path, byteCount: 50)])
            #expect(events.last == .storeStat(path: path, size: 150))
        }
    }

    @Test("a write that fails after its bytes reached the server invalidates the file")
    func failedWrite() async throws {
        try await withCacheTestDirectory { connection, directory in
            let path = "\(directory)/file"
            try await makeRemoteFile(connection, path: path, contents: Self.payload.prefix(100))
            let cache = RecordingCache()
            connection.attachCache(cache)

            let file = try await connection.openFile([.read, .write], path: path)
            await cache.reset()
            // A cancelled task stops before its first chunk: nothing reached the server, so nothing is reported.
            let cancelled = Task {
                while !Task.isCancelled {
                    await Task.yield()
                }
                return try await file.write(Self.payload.prefix(10))
            }
            cancelled.cancel()
            await #expect(throws: CancellationError.self) {
                _ = try await cancelled.value
            }
            let afterCancel = await cache.events

            // A write the server refuses, past the largest offset it takes: the refused chunk may have reached the file
            // as far as the connection knows, so the file is invalidated.
            await cache.reset()
            let refused = await Result {
                try await file.pwrite(Self.payload.prefix(20), at: UInt64(Int64.max) - 10, blockSize: 10)
            }
            let afterRefusal = await cache.events
            try await file.close()

            #expect(afterCancel.isEmpty)
            if case .success = refused {
                Issue.record("a write past the largest offset succeeded")
            }
            #expect(afterRefusal == [.invalidate(path: path)])
        }
    }

    @Test("stats and listings come from the cache when it answers, and from the server otherwise")
    func metadata() async throws {
        try await withCacheTestDirectory { connection, directory in
            let file = "\(directory)/file"
            let missing = "\(directory)/missing"
            try await makeRemoteFile(connection, path: file, contents: Self.payload.prefix(10))
            let otherStat = try #require(try await connection.stat(path: TestContent.helloPath))
            let otherListing = try await connection.listDirectory(path: TestContent.testdirPath)
            let cache = RecordingCache()
            connection.attachCache(cache)

            let stat = try await connection.stat(path: file)
            let listing = try await connection.listDirectory(path: directory)
            let missingStat = try await connection.stat(path: missing)

            await cache.answerStat(.doesNotExist, path: file)
            let cachedMissing = try await connection.stat(path: file)
            let fileStat = try await connection.statFile(path: file)

            await cache.answerStat(.exists(otherStat), path: file)
            let cachedStat = try await connection.stat(path: file)

            await cache.answerListing(otherListing, path: directory)
            let cachedListing = try await connection.listDirectory(path: directory)

            #expect(stat?.size == 10)
            #expect(listing.map(\.name).contains("file"))
            #expect(missingStat == nil)
            #expect(cachedMissing == nil)
            #expect(fileStat == nil)
            #expect(cachedStat == otherStat)
            #expect(cachedListing == otherListing)
            #expect(await cache.events == [
                .retrieveStat(path: file),
                .storeStat(path: file, size: 10),
                .retrieveDirectoryListing(path: directory),
                .storeDirectoryListing(path: directory, names: Set(listing.map(\.name))),
                .retrieveStat(path: missing),
                .storeStat(path: missing, size: nil),
                .retrieveStat(path: file),
                .retrieveStat(path: file),
                .retrieveStat(path: file),
                .retrieveDirectoryListing(path: directory),
            ])
            #expect(await cache.requestContractViolations() == [])
        }
    }

    @Test("changes made through the connection are reported, also when their calls fail")
    func changes() async throws {
        try await withCacheTestDirectory { connection, directory in
            let subdirectory = "\(directory)/sub"
            let file = "\(directory)/file"
            let renamed = "\(directory)/renamed"
            let copy = "\(directory)/copy"
            let link = "\(directory)/link"
            let hardLink = "\(directory)/hard"
            let missing = "\(directory)/missing"
            let cache = RecordingCache()
            connection.attachCache(cache)

            try await connection.createDirectory(path: subdirectory)
            let created = try await connection.openFile([.write, .create], path: file)
            try await created.close()
            try await connection.truncateFile(path: file, toSize: 0)
            try await connection.changeDate(path: file, modification: Date(timeIntervalSince1970: 1_000_000))
            try await connection.changeAttributes(path: file) { $0.union(.archive) }
            _ = try? await connection.setSecurityDescriptor(SMBSecurityDescriptor(), path: file)
            try await connection.copyFile(from: file, to: copy)
            try await connection.rename(from: file, to: renamed)
            try await connection.createSymLink(path: link, destination: "renamed", isDirectory: false)
            _ = try? await connection.createHardLink(path: hardLink, existingPath: renamed)
            try? await connection.deleteFile(path: hardLink)
            try await connection.deleteFile(path: link)
            try await connection.deleteFile(path: renamed)
            try await connection.deleteFile(path: copy)
            await #expect(throws: SMBError.self) {
                try await connection.deleteFile(path: missing)
            }
            await #expect(throws: SMBError.self) {
                try await connection.rename(from: missing, to: file)
            }
            try await connection.delete(path: subdirectory)

            #expect(await cache.events.filter(\.isChange) == [
                .invalidate(path: subdirectory),
                .invalidate(path: file),
                .invalidate(path: file),
                .invalidate(path: file),
                .invalidate(path: file),
                .invalidate(path: file),
                .invalidate(path: copy),
                .didRename(from: file, to: renamed),
                .invalidate(path: link),
                .invalidate(path: hardLink),
                .invalidate(path: renamed),
                .invalidate(path: hardLink),
                .invalidate(path: link),
                .invalidate(path: renamed),
                .invalidate(path: copy),
                .invalidate(path: missing),
                .invalidate(path: missing),
                .invalidate(path: file),
                .invalidate(path: subdirectory),
            ])
            #expect(await cache.requestContractViolations() == [])
        }
    }

    @Test("open files keep their cache, forks made after attaching inherit it, and disconnecting detaches it")
    func lifecycle() async throws {
        try await withCacheTestDirectory { connection, directory in
            let path = "\(directory)/file"
            try await makeRemoteFile(connection, path: path, contents: Self.payload.prefix(100))
            let control = try await connection.fork()
            let cache = RecordingCache()
            connection.attachCache(cache)
            let fork = try await connection.fork()

            let kept = try await connection.openFile([.read], path: path)
            connection.detachCache()
            let uncached = try await connection.openFile([.read], path: path)
            await cache.reset()

            _ = try await kept.read(upTo: 10)
            _ = try await uncached.read(upTo: 10)
            _ = try await control.stat(path: path)
            let eventsAfterDetach = await cache.events

            await cache.reset()
            _ = try await fork.stat(path: path)
            let forkEvents = await cache.events
            let forkHadCache = fork.hasCacheAttached()
            try await fork.close()

            try await kept.close()
            try await uncached.close()
            try await control.close()

            #expect(eventsAfterDetach == [
                .retrieveBlock(path: path, offset: 0, upTo: 10),
                .storeBlock(path: path, offset: 0, data: Self.payload.prefix(10), source: .download),
            ])
            #expect(forkEvents == [
                .retrieveStat(path: path),
                .storeStat(path: path, size: 100),
            ])
            #expect(forkHadCache)
            #expect(!fork.hasCacheAttached())
            #expect(!control.hasCacheAttached())
        }
    }

    @Test("transfers read and write through the cache")
    func transfers() async throws {
        try await withCacheTestDirectory { connection, directory in
            let remote = "\(directory)/uploaded"
            let content = Self.payload.prefix(3000)
            let local = FileManager.default.temporaryDirectory.appendingPathComponent(uniquePath("cache-upload"))
            let downloaded = FileManager.default.temporaryDirectory.appendingPathComponent(uniquePath("cache-down"))
            try content.write(to: local)
            defer {
                try? FileManager.default.removeItem(at: local)
                try? FileManager.default.removeItem(at: downloaded)
            }
            let cache = RecordingCache()
            connection.attachCache(cache)

            try await connection.upload(from: local, to: remote, bufferSize: 1000) { _, _, _, _ in true }
            let uploadEvents = await cache.events

            // The download is served from what the cache answers, so its bytes are told apart from the server's.
            let fake = Data(repeating: 0x5A, count: content.count)
            await cache.answerBlock(fake, path: remote, offset: 0)
            await cache.reset()
            try await connection.download(from: remote, to: downloaded, bufferSize: 8192) { _, _, _, _ in
                true
            }
            let downloadEvents = await cache.events

            #expect(try Data(contentsOf: downloaded) == fake)
            #expect(try await connection.loadFile(path: remote).count == content.count)

            // The atomic upload writes a temporary file, then renames it to the destination.
            let renames = uploadEvents.compactMap { event -> (String, String)? in
                switch event {
                case let .didRename(from, to):
                    (from, to)
                default:
                    nil
                }
            }
            let temporary = try #require(renames.last?.0)
            #expect(renames.last?.1 == remote)
            #expect(uploadEvents.contains(.storeBlock(
                path: temporary,
                offset: 0,
                data: content.prefix(1000),
                source: .upload
            )))
            #expect(uploadEvents.contains(.storeStat(path: temporary, size: UInt64(content.count))))
            #expect(downloadEvents.contains(.retrieveBlock(path: remote, offset: 0, upTo: FileSize(content.count))))
            #expect(!downloadEvents.contains {
                switch $0 {
                case .storeBlock:
                    true
                default:
                    false
                }
            })
            #expect(await cache.requestContractViolations() == [])
        }
    }

    @Test("compareFiles reads through the cache")
    func compare() async throws {
        try await withCacheTestDirectory { connection, directory in
            let first = "\(directory)/a"
            let second = "\(directory)/b"
            try await makeRemoteFile(connection, path: first, contents: Self.payload.prefix(1000))
            try await makeRemoteFile(connection, path: second, contents: Self.payload.prefix(1000))
            let identicalOnServer = try await connection.compareFiles(first, second)

            let cache = RecordingCache()
            await cache.answerBlock(Data(repeating: 0, count: 1000), path: second, offset: 0)
            connection.attachCache(cache)
            let identicalThroughCache = try await connection.compareFiles(first, second)

            #expect(identicalOnServer)
            #expect(!identicalThroughCache)
            #expect(await cache.events.contains { $0.isBlockEvent && $0.paths == [second] })
        }
    }

    @Test("compareFiles tells a file that grows between its stat and its opening from one that did not")
    func compareWhileGrowing() async throws {
        let contents = Self.payload.prefix(1000)
        let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: local) }
        try contents.write(to: local)

        try await withCacheTestDirectory { connection, directory in
            let other = try await connection.fork()
            let reference = "\(directory)/reference"
            try await makeRemoteFile(other, path: reference, contents: contents)

            for remoteOnly in [true, false] {
                let growing = "\(directory)/growing-\(remoteOnly)"
                try await makeRemoteFile(other, path: growing, contents: contents)

                // Holding the report of the stat holds the comparison before it opens the file.
                let cache = RecordingCache()
                connection.attachCache(cache)
                await cache.holdNextStore()
                async let equal = remoteOnly
                    ? connection.compareFiles(growing, reference)
                    : connection.compareFiles(local: local, remote: growing)
                await cache.waitForHeldStore()
                let grown = await Result(awaiting: {
                    try await overwriteRemote(other, growing, at: 1000, with: Data("more".utf8))
                })
                await cache.releaseHeldStore()

                #expect(try await !equal, "remote only: \(remoteOnly)")
                try grown.get()
                #expect(await cache.requestContractViolations() == [])
            }
            try await other.close()
        }
    }
}

extension Result {
    /// The error, or `nil` on success.
    var error: Failure? {
        switch self {
        case let .failure(error):
            error
        default:
            nil
        }
    }
}
