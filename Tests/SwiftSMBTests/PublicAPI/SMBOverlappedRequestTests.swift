@testable import SwiftSMB
import Foundation
import Testing

/// Requests that share a connection: blocks of one transfer, positional reads and writes, and stats.
@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBOverlappedRequestTests {
    /// Bytes that repeat with no block size as their period, so a misplaced block shows.
    private static func pattern(_ count: Int, seed: UInt64 = 1) -> Data {
        var state = seed
        var data = Data(capacity: count + 8)
        while data.count < count {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            withUnsafeBytes(of: state) { data.append(contentsOf: $0) }
        }
        return data.prefix(count)
    }

    private static func connect(
        blockSize: FileSize? = nil,
        dialect: SMBConfiguration.DialectPreference = .any,
        encryption: SMBConfiguration.Encryption = .automatic,
        timeout: TimeInterval? = nil
    ) async throws -> SMBClient {
        try await SMBClient(
            SMBLocation(host: "localhost", port: 44445),
            share: TestShare.private,
            credentials: SMBCredentials(user: TestCredentials.user, password: TestCredentials.password),
            configuration: SMBConfiguration(
                timeout: timeout,
                dialect: dialect,
                encryption: encryption,
                blockSize: blockSize
            )
        )
    }

    /// Polls `condition` until it holds or `seconds` pass, and returns whether it holds.
    ///
    /// It does not throw when the time is up, so a test that holds a context queue always gets to release it.
    private static func eventually(
        within seconds: TimeInterval = 30,
        _ condition: () async -> Bool
    ) async -> Bool {
        let deadline = DispatchTime.now() + seconds
        while await !condition() {
            guard !Task.isCancelled, DispatchTime.now() < deadline else { return false }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        return true
    }

    /// Runs `body` on the context queue, once the batch being served has ended.
    ///
    /// A batch answers its last request a moment before it closes, and before libsmb2 is done with the reply. Unlike
    /// `Bridge.perform(context:_:)`, this does not close an open batch, so one that was left open shows.
    private static func afterBatch<T: Sendable>(
        on context: Bridge.Context,
        _ body: @escaping @Sendable () -> T
    ) async -> T {
        await withCheckedContinuation { continuation in
            context.queue.async { continuation.resume(returning: body()) }
        }
    }

    /// The requests that wait in the open batch, or `nil` if none is open.
    private static func arrivalCount(in context: Bridge.Context) -> Int? {
        context.protectedOpenBatch.withLock { $0?.arrivals.count }
    }

    @Test("blocks are 2 MiB by default, clamped to what the server accepts")
    func defaultBlockSize() async throws {
        let connection = try await Self.connect()
        defer { try? await connection.close() }
        #expect(connection.acceptedReadBlockSize == min(2 * 1024 * 1024, connection.maxReadSize))
        #expect(connection.acceptedWriteBlockSize == min(2 * 1024 * 1024, connection.maxWriteSize))
    }

    struct RoundTrip: Sendable {
        let size: Int
        var blockSize: FileSize?
        var dialect: SMBConfiguration.DialectPreference = .any
    }

    private static let roundTrips: [RoundTrip] = [
        // Not a whole number of blocks, exactly some blocks, and less than one.
        RoundTrip(size: 20_983_865),
        RoundTrip(size: 8_388_608),
        RoundTrip(size: 5000),
        RoundTrip(size: 3_145_735, blockSize: 65536),
        RoundTrip(size: 3_145_735, dialect: .exact(.smb2_10)),
    ]

    @Test("a file survives an upload, a download, and reads and writes in memory", arguments: roundTrips)
    func roundTrip(_ trip: RoundTrip) async throws {
        let connection = try await Self.connect(blockSize: trip.blockSize, dialect: trip.dialect)
        try await checkRoundTrip(size: trip.size, on: connection)
    }

    @Test("a file survives the round trip over a sealed connection")
    func sealedRoundTrip() async throws {
        try await checkRoundTrip(
            size: 9 * 1024 * 1024 + 1,
            on: Self.connect(dialect: .exact(.smb3_11), encryption: .required)
        )
    }

    private func checkRoundTrip(size: Int, on connection: SMBClient) async throws {
        defer { try? await connection.close() }
        let remote = uniquePath("overlapped")
        defer { try? await connection.delete(path: remote) }
        let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let back = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: local)
            try? FileManager.default.removeItem(at: back)
        }
        let expected = Self.pattern(size)
        try expected.write(to: local)

        for atomic in [true, false] {
            let uploaded = SendableBox<[FileSize]>([])
            try await connection.upload(from: local, to: remote, overwrite: true, atomic: atomic) { done, _, _, _ in
                uploaded.value.append(done)
                return true
            }
            #expect(uploaded.value == uploaded.value.sorted())
            #expect(uploaded.value.last == FileSize(size))
            let loaded = try await connection.loadFile(path: remote)
            #expect(loaded == expected)
        }

        let downloaded = SendableBox<[FileSize]>([])
        try await connection.download(from: remote, to: back) { done, _, _, _ in
            downloaded.value.append(done)
            return true
        }
        #expect(downloaded.value == downloaded.value.sorted())
        let received = try Data(contentsOf: back)
        #expect(received == expected)

        try await connection.dumpToFile(Self.pattern(size, seed: 2), path: remote)
        let rewritten = try await connection.loadFile(path: remote)
        #expect(rewritten == Self.pattern(size, seed: 2))
    }

    @Test("a long read or write moves the file's offset past its bytes, and a positional one leaves it alone")
    func offsets() async throws {
        let connection = try await Self.connect(blockSize: 65536)
        defer { try? await connection.close() }
        let remote = uniquePath("overlapped-offsets")
        defer { try? await connection.delete(path: remote) }
        let file = try await connection.openFile([.read, .write, .create, .truncate], path: remote)
        defer { try? await file.close() }
        let data = Self.pattern(1_000_000)

        #expect(try await file.write(data.dropFirst(10)) == 999_990)
        #expect(try await file.seek(offset: 0, from: .current) == 999_990)
        #expect(try await file.pwrite(data, at: 5) == 1_000_000)
        #expect(try await file.seek(offset: 0, from: .current) == 999_990)

        try await file.seek(offset: 5, from: .start)
        let first = try await file.read(upTo: 300_000)
        #expect(first == data.prefix(300_000))
        #expect(try await file.seek(offset: 0, from: .current) == 300_005)
        let rest = try await file.readAll()
        #expect(rest == data.dropFirst(300_000))
        #expect(try await file.readAll() == nil)
        #expect(try await file.pread(upTo: 500_000, at: 1_000_005) == nil)
        let tail = try await file.pread(upTo: 500_000, at: 900_005)
        #expect(tail == data.suffix(100_000))
    }

    @Test("a long append goes to the end of the file")
    func append() async throws {
        let connection = try await Self.connect(blockSize: 65536)
        defer { try? await connection.close() }
        let remote = uniquePath("overlapped-append")
        defer { try? await connection.delete(path: remote) }
        let data = Self.pattern(500_000)
        try await connection.dumpToFile(data.prefix(100), path: remote)
        try await connection.dumpToFile(data.dropFirst(100), path: remote, flags: [.write, .append])
        let loaded = try await connection.loadFile(path: remote)
        #expect(loaded == data)
    }

    @Test("concurrent stats each get their own answer")
    func concurrentStats() async throws {
        let connection = try await Self.connect()
        defer { try? await connection.close() }
        let directory = uniquePath("overlapped-stats")
        try await connection.createDirectory(path: directory)
        defer { try? await connection.delete(path: directory) }
        for size in 1 ... 5 {
            try await connection.dumpToFile(Data(count: size), path: "\(directory)/\(size)")
        }

        let sizes = try await withThrowingTaskGroup(of: (Int, FileSize?).self) { group in
            for index in 0 ..< 300 {
                group.addTask {
                    // Every sixth does not exist, and must not spoil the answer of its neighbours.
                    try await (index, connection.stat(path: "\(directory)/\(index % 6)")?.size)
                }
            }
            return try await group.reduce(into: [Int: FileSize?]()) { $0[$1.0] = $1.1 }
        }
        #expect(sizes.count == 300)
        for (index, size) in sizes {
            #expect(size == (index % 6 == 0 ? nil : FileSize(index % 6)))
        }
    }

    @Test("stats requested together overlap on the wire")
    func statsShareABatch() async throws {
        try await withPrivateShare { context in
            // Holds the queue until every stat is waiting, so they can only be sent together.
            let release = DispatchSemaphore(value: 0)
            context.enqueue { release.wait() }
            async let stats = withThrowingTaskGroup(of: Bridge.Stat.self) { group in
                for _ in 0 ..< 20 {
                    group.addTask { try await Bridge.fileStatistics(context: context, path: "largefile.bin") }
                }
                return try await group.reduce(into: 0) { count, _ in count += 1 }
            }
            #expect(await Self.eventually { Self.arrivalCount(in: context) == 20 })
            release.signal()
            let answers = try await stats
            #expect(answers == 20)
            #expect(await Self.afterBatch(on: context) { !context.hasOpenBatch })
        }
    }

    @Test("an operation that runs alone keeps its place between overlapped ones")
    func keepsOrderAroundExclusiveOperations() async throws {
        try await withPrivateShare { context in
            let release = DispatchSemaphore(value: 0)
            context.enqueue { release.wait() }
            async let before = Bridge.fileStatistics(context: context, path: "largefile.bin")
            #expect(await Self.eventually { context.hasOpenBatch })
            let first = context.protectedOpenBatch.current
            async let alone: Void = Bridge.echo(context: context)
            #expect(await Self.eventually { !context.hasOpenBatch })
            async let after = Bridge.fileStatistics(context: context, path: "largefile.bin")
            #expect(await Self.eventually { context.hasOpenBatch })
            #expect(context.protectedOpenBatch.current !== first)
            release.signal()
            _ = try await (before, alone, after)
        }
    }

    @Test("a request that was sent right away is known to be on its way")
    func marksRequestsSentRightAway() async throws {
        try await withPrivateShare { context in
            let file = try await Bridge.open(context: context, path: "largefile.bin")
            #expect(!context.hasRequestsWithoutTimeout)
            // Hold the queue, so that both go in one batch.
            let release = DispatchSemaphore(value: 0)
            context.enqueue { release.wait() }
            async let read = Bridge.read(context: context, file: file, count: 1 << 20, offset: 0)
            #expect(await Self.eventually { Self.arrivalCount(in: context) == 1 })
            async let isKnown: Bool = Bridge
                .performOverlapped(context: context, isWithdrawable: false) { context, call in
                    call.resolve(.success(context.raw.pointee.outqueue == nil && context.hasRequestsWithoutTimeout))
                }
            #expect(await Self.eventually { Self.arrivalCount(in: context) == 2 })
            release.signal()
            #expect(try await isKnown)
            #expect(try await read.count == 1 << 20)
            #expect(await Self.afterBatch(on: context) { !context.hasRequestsWithoutTimeout })
            try await Bridge.close(context: context, file: file)
        }
    }

    @Test("a read after others that were cancelled does not take missing credits for the end of the file")
    func readAfterCancelledReadsWithoutCredits() async throws {
        let connection = try await Self.connect()
        defer { try? await connection.close() }
        let file = try await connection.openFile([.read], path: "largefile.bin")
        defer { try? await file.close() }
        let context = try connection.requireContext()
        // More than the credits pay for, so that the last ones wait.
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0 ..< 200 {
                group.addTask { _ = try await file.pread(upTo: 1 << 20, at: 0) }
            }
            // The first answer shows that the requests are on their way.
            try await group.next()
            group.cancelAll()
            // The answers of the others do not matter, and most are cancellations.
            while await group.nextResult() != nil {
            }
        }
        let read = try await file.read(upTo: 1 << 20)
        #expect(read?.count == 1 << 20)
        #expect(!context.hasRequestsWithoutTimeout)
    }

    @Test("a cancelled read leaves the connection usable, and its late answer harms nobody", arguments: [nil, 1.0])
    func cancelledRead(timeout: TimeInterval?) async throws {
        let connection = try await Self.connect(timeout: timeout)
        defer { try? await connection.close() }
        let remote = uniquePath("overlapped-cancel")
        defer { try? await connection.delete(path: remote) }
        let data = Self.pattern(24 * 1024 * 1024)
        try await connection.dumpToFile(data, path: remote)
        let file = try await connection.openFile([.read], path: remote)
        defer { try? await file.close() }

        for delay in [0, 200_000, 1_000_000, 3_000_000] as [UInt64] {
            let task = Task { try await file.pread(upTo: FileSize(data.count), at: 0) }
            try await Task.sleep(nanoseconds: delay)
            task.cancel()
            _ = await task.result

            try await file.seek(offset: 777, from: .start)
            let read = try await file.read(upTo: 4096)
            #expect(read == data[777 ..< 777 + 4096])
            let size = try await connection.stat(path: remote)?.size
            #expect(size == FileSize(data.count))
        }
    }

    @Test("a cancelled upload removes its temporary file")
    func cancelledUpload() async throws {
        let connection = try await Self.connect(blockSize: 65536)
        defer { try? await connection.close() }
        let directory = uniquePath("overlapped-cancel-upload")
        try await connection.createDirectory(path: directory)
        defer { try? await connection.delete(path: directory) }
        let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Self.pattern(8 * 1024 * 1024).write(to: local)
        defer { try? FileManager.default.removeItem(at: local) }

        await #expect(throws: SMBFileTransferErrors.transferCancelled) {
            try await connection.upload(from: local, to: "\(directory)/file") { done, _, _, _ in done < 1_000_000 }
        }
        #expect(try await connection.listDirectory(path: directory).isEmpty)
    }

    @Test("a stopped upload in place leaves exactly the bytes it reported, and resumes")
    func stoppedUploadInPlace() async throws {
        let connection = try await Self.connect(blockSize: 65536)
        defer { try? await connection.close() }
        let remote = uniquePath("overlapped-resume")
        defer { try? await connection.delete(path: remote) }
        let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let data = Self.pattern(4 * 1024 * 1024 + 99)
        try data.write(to: local)
        defer { try? FileManager.default.removeItem(at: local) }

        let reported = SendableBox<FileSize>(0)
        await #expect(throws: SMBFileTransferErrors.transferCancelled) {
            try await connection.upload(from: local, to: remote, atomic: false) { done, _, _, _ in
                reported.value = done
                return done < 1_000_000
            }
        }
        #expect(try await connection.stat(path: remote)?.size == reported.value)
        try await connection.upload(from: local, to: remote, resume: true, atomic: true)
        let loaded = try await connection.loadFile(path: remote)
        #expect(loaded == data)
    }

    @Test("an interrupted write leaves a prefix of the data, without holes")
    func interruptedWriteLeavesPrefix() async throws {
        let connection = try await Self.connect(blockSize: 65536)
        defer { try? await connection.close() }
        let remote = uniquePath("overlapped-prefix")
        defer { try? await connection.delete(path: remote) }
        let data = Self.pattern(32 * 1024 * 1024)
        var partial = 0

        // A busy machine can outlast every delay, so the first write is interrupted once some of it has arrived.
        for delay in [nil, 500_000, 2_000_000, 5_000_000, 10_000_000, 20_000_000] as [UInt64?] {
            try await connection.dumpToFile(Data(), path: remote)
            let file = try await connection.openFile([.read, .write], path: remote)
            let task = Task { try await file.write(data) }
            if let delay {
                try await Task.sleep(nanoseconds: delay)
            }
            else {
                #expect(await Self.eventually { await (try? file.stat.size) ?? 0 > 0 })
            }
            task.cancel()
            let result = await task.result

            let size = try await file.stat.size
            #expect(try await file.seek(offset: 0, from: .current) == size)
            try await file.close()
            let loaded = try await connection.loadFile(path: remote)
            #expect(FileSize(loaded.count) == size)
            #expect(loaded == data.prefix(loaded.count))
            if case .failure = result, size > 0 {
                partial += 1
            }
        }
        #expect(partial > 0)
    }

    @Test("many transfers and stats share one connection")
    func mixedLoad() async throws {
        let connection = try await Self.connect()
        defer { try? await connection.close() }
        let directory = uniquePath("overlapped-mixed")
        try await connection.createDirectory(path: directory)
        defer { try? await connection.delete(path: directory) }

        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0 ..< 6 {
                group.addTask {
                    let path = "\(directory)/\(index)"
                    let data = Self.pattern(5 * 1024 * 1024 + index, seed: UInt64(index))
                    try await connection.dumpToFile(data, path: path)
                    let loaded = try await connection.loadFile(path: path)
                    #expect(loaded == data)
                    try await connection.rename(from: path, to: path + "-renamed")
                    #expect(try await connection.stat(path: path) == nil)
                    #expect(try await connection.stat(path: path + "-renamed")?.size == FileSize(data.count))
                }
            }
            try await group.waitForAll()
        }
    }
}
