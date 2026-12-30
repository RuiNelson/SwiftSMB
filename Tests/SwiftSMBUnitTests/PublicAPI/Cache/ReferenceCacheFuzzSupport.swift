@testable import SwiftSMB
import Foundation
import Testing

// MARK: Fuzzing

/// Marks a randomized test that runs many seeds: skips it when `SWIFTSMB_SKIP_FUZZ_TESTS` is set, and otherwise runs it
/// on threads of its own.
struct FuzzingTrait: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool {
        true
    }

    func prepare(for test: Test) async throws {
        try await ConditionTrait.enabled(
            if: ProcessInfo.processInfo.environment["SWIFTSMB_SKIP_FUZZ_TESTS"] == nil,
            "SWIFTSMB_SKIP_FUZZ_TESTS is set"
        )
        .prepare(for: test)
    }

    func provideScope(
        for _: Test,
        testCase _: Test.Case?,
        performing function: @Sendable () async throws -> Void
    ) async throws {
        if #available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, macCatalyst 18, *) {
            try await withTaskExecutorPreference(FuzzingExecutor.shared, operation: function)
        }
        else {
            try await function()
        }
    }
}

extension Trait where Self == FuzzingTrait {
    /// Marks a randomized test that runs many seeds, and skips it when `SWIFTSMB_SKIP_FUZZ_TESTS` is set.
    ///
    /// These tests keep every core busy for minutes on a small machine, which slows down the timing-sensitive tests
    /// running beside them, so CI skips them; run them locally (and longer with `SWIFTSMB_CACHE_FUZZ_SCALE`).
    static var fuzzing: Self {
        Self()
    }
}

/// Runs the randomized tests, with their child tasks and the actors they call, on as many threads as there are cores.
///
/// They hardly ever wait, so on the cooperative pool they would hold all its threads, and a test beside them whose
/// operation has finished would only find out many seconds later. Between threads, the system shares the cores.
///
/// (A concurrent dispatch queue in place of these threads doubles the time that the tests take.)
@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, macCatalyst 18, *)
private final class FuzzingExecutor: TaskExecutor, @unchecked Sendable {
    static let shared = FuzzingExecutor()

    private let condition = NSCondition()
    /// The jobs to run, from `firstJob` on. Guarded by `condition`.
    private var jobs: [UnownedJob] = []
    private var firstJob = 0

    /// The threads last as long as the process.
    private init() {
        for _ in 0 ..< ProcessInfo.processInfo.activeProcessorCount {
            let thread = Thread { [unowned self] in
                while true {
                    nextJob().runSynchronously(on: asUnownedTaskExecutor())
                }
            }
            thread.name = "SwiftSMBTests.fuzzing"
            thread.start()
        }
    }

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        condition.lock()
        jobs.append(job)
        condition.signal()
        condition.unlock()
    }

    private func nextJob() -> UnownedJob {
        condition.lock()
        defer { condition.unlock() }
        while firstJob == jobs.count {
            condition.wait()
        }
        let job = jobs[firstJob]
        firstJob += 1
        if firstJob == jobs.count {
            jobs.removeAll(keepingCapacity: true)
            firstJob = 0
        }
        return job
    }
}

// MARK: Deterministic randomness

/// SplitMix64: one seed gives one sequence, on every run, so a failing randomized test can be run again.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    /// Seeds start far apart in the generator's one sequence, so that the runs of two seeds share nothing: started side
    /// by side, one would be the other a few values late.
    init(seed: UInt64) {
        state = seed
        state = next()
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    /// A value in `range`.
    mutating func int(_ range: ClosedRange<Int>) -> Int {
        .random(in: range, using: &self)
    }

    /// `true` with the given probability.
    mutating func chance(_ probability: Double) -> Bool {
        Double.random(in: 0 ..< 1, using: &self) < probability
    }

    /// One of `items`, which must not be empty.
    mutating func pick<T>(_ items: [T]) -> T {
        items[int(0 ... items.count - 1)]
    }

    /// `count` random bytes.
    mutating func bytes(_ count: Int) -> Data {
        Data((0 ..< count).map { _ in UInt8(truncatingIfNeeded: next()) })
    }
}

// MARK: Shared helpers

/// Helpers shared by the unit, randomized, and edge-case tests of ``SMBReferenceCache``.
enum CacheFuzz {
    /// The seeds a randomized test runs with: `count` of them, counting up from zero.
    ///
    /// `SWIFTSMB_CACHE_FUZZ_SEED` runs that one seed only, to reproduce a failure. `SWIFTSMB_CACHE_FUZZ_SCALE`
    /// multiplies
    /// `count`, for a longer soak.
    static func seeds(_ count: Int) -> [UInt64] {
        let environment = ProcessInfo.processInfo.environment
        if let only = environment["SWIFTSMB_CACHE_FUZZ_SEED"].flatMap(UInt64.init) {
            return [only]
        }

        let scale = environment["SWIFTSMB_CACHE_FUZZ_SCALE"].flatMap(Int.init) ?? 1
        return (0 ..< UInt64(count * max(scale, 1))).map(\.self)
    }

    /// How many of the last steps a failing randomized test reports: `SWIFTSMB_CACHE_FUZZ_LOG_LINES`, 30 by default.
    static var logLines: Int {
        ProcessInfo.processInfo.environment["SWIFTSMB_CACHE_FUZZ_LOG_LINES"].flatMap(Int.init) ?? 30
    }

    /// Runs `body` once per seed, in parallel, and fails with the first seed that reports something wrong, naming the
    /// others.
    ///
    /// - Parameter body: Returns what went wrong for a seed, or `nil`.
    static func forEachSeed(
        _ seeds: [UInt64],
        sourceLocation: SourceLocation = #_sourceLocation,
        _ body: @escaping @Sendable (UInt64) async -> String?
    ) async {
        var failures: [(seed: UInt64, failure: String)] = []

        await withTaskGroup(of: (UInt64, String?).self) { group in
            for seed in seeds {
                group.addTask {
                    await (seed, body(seed))
                }
            }

            for await (seed, failure) in group {
                if let failure {
                    failures.append((seed, failure))
                }
            }
        }

        failures.sort { $0.seed < $1.seed }
        if let first = failures.first {
            Issue.record(
                """
                \(failures.count) of \(seeds.count) seeds failed: \(failures.map(\.seed)). The first:
                \(first.failure)
                """,
                sourceLocation: sourceLocation
            )
        }
    }

    // MARK: Values

    /// A stat as the server reports it.
    static func stat(
        type: SMBStat.NodeType,
        size: UInt64,
        modificationTime: UInt64,
        changeTime: UInt64?,
        attributes: SMBStat.Attributes = [],
        accessTime: UInt64 = 99,
        creationTime: UInt64 = 1,
        inode: UInt64 = 0
    ) -> SMBStat {
        SMBStat(
            type: type,
            size: size,
            attributes: attributes,
            modificationTime: SMBStat.Timestamp(seconds: Int64(modificationTime), nanoseconds: 500),
            changeTime: SMBStat.Timestamp(seconds: Int64(changeTime ?? modificationTime), nanoseconds: 700),
            accessTime: SMBStat.Timestamp(seconds: Int64(accessTime)),
            creationTime: SMBStat.Timestamp(seconds: Int64(creationTime)),
            inode: inode
        )
    }

    /// A stat of a regular file.
    static func file(
        size: UInt64,
        modificationTime: UInt64 = 1000,
        changeTime: UInt64? = nil,
        accessTime: UInt64 = 99,
        creationTime: UInt64 = 1,
        inode: UInt64 = 0
    ) -> SMBStat {
        stat(
            type: .file,
            size: size,
            modificationTime: modificationTime,
            changeTime: changeTime,
            accessTime: accessTime,
            creationTime: creationTime,
            inode: inode
        )
    }

    /// A stat of a directory.
    static func directory(modificationTime: UInt64 = 1000, inode: UInt64 = 0) -> SMBStat {
        stat(
            type: .directory,
            size: 0,
            modificationTime: modificationTime,
            changeTime: nil,
            attributes: .directory,
            inode: inode
        )
    }

    /// A stat of a symbolic link, as a listing reports it.
    static func link(modificationTime: UInt64 = 1000, inode: UInt64 = 0) -> SMBStat {
        stat(
            type: .link,
            size: 7,
            modificationTime: modificationTime,
            changeTime: nil,
            attributes: .reparsePoint,
            inode: inode
        )
    }

    /// A directory entry named `name`.
    static func entry(_ name: String, _ stat: SMBStat) -> SMBDirectory.Entry {
        SMBDirectory.Entry(name: name, stat: stat)
    }

    /// The entry named `name` of `directory`, as the connection makes it.
    static func entry(_ name: String, in directory: String, _ stat: SMBStat) -> SMBDirectory.Entry {
        SMBDirectory.Entry(name: name, inDirectory: directory, stat: stat)
    }

    /// `count` bytes counting up from `first`, so bytes from different places never match.
    static func bytes(_ count: Int, from first: Int = 0) -> Data {
        Data((0 ..< count).map { UInt8(truncatingIfNeeded: first + $0) })
    }

    // MARK: Calls, the way the connection makes them

    /// Hands the cache a stat the way the connection does when the cache does not answer: a lookup, the store, and the
    /// end of the request.
    static func stat(_ cache: any SMBBlockLevelReadCache, _ result: SMBStat?, path: String) async {
        let request = SMBCache.RequestID()
        _ = await cache.retrieveStat(path: path, request: request)
        await cache.storeStat(result, path: path, request: request)
        await cache.requestEnded(request)
    }

    /// Hands the cache the stat of the open file that a link left to the client leads to, the way the connection does.
    static func linkTargetStat(_ cache: any SMBBlockLevelReadCache, _ target: SMBStat, path: String) async {
        let request = SMBCache.RequestID()
        await cache.beginRequest(request)
        await cache.storeLinkTargetStat(target, path: path, request: request)
        await cache.requestEnded(request)
    }

    /// Hands the cache a listing the way the connection does when the cache does not answer.
    static func list(_ cache: any SMBBlockLevelReadCache, _ entries: [SMBDirectory.Entry], path: String) async {
        let request = SMBCache.RequestID()
        _ = await cache.retrieveDirectoryListing(path: path, request: request)
        await cache.storeDirectoryListing(entries, path: path, request: request)
        await cache.requestEnded(request)
    }

    /// Hands the cache downloaded bytes the way the connection does: a lookup that does not cover them, the store, and
    /// the end of the request.
    static func download(_ cache: any SMBBlockLevelReadCache, _ data: Data, path: String, offset: UInt64 = 0) async {
        let request = SMBCache.RequestID()
        _ = await cache.retrieveBlock(path: path, offset: offset, upTo: .max, request: request)
        await cache.storeBlock(data, path: path, offset: offset, source: .download, request: request)
        await cache.requestEnded(request)
    }

    /// Hands the cache bytes written through the connection.
    static func upload(_ cache: any SMBBlockLevelReadCache, _ data: Data, path: String, offset: UInt64 = 0) async {
        await cache.storeBlock(data, path: path, offset: offset, source: .upload, request: nil)
    }

    /// Asks the cache for bytes, ending the request at once.
    static func retrieve(
        _ cache: any SMBBlockLevelReadCache,
        path: String,
        offset: UInt64 = 0,
        upTo: FileSize
    ) async -> Data? {
        let request = SMBCache.RequestID()
        let data = await cache.retrieveBlock(path: path, offset: offset, upTo: upTo, request: request)
        await cache.requestEnded(request)
        return data
    }

    /// Asks the cache for a stat, ending the request at once.
    static func cachedStat(_ cache: any SMBBlockLevelReadCache, path: String) async -> SMBCache.CachedStat? {
        let request = SMBCache.RequestID()
        let answer = await cache.retrieveStat(path: path, request: request)
        await cache.requestEnded(request)
        return answer
    }

    /// Asks the cache for a listing, ending the request at once.
    static func cachedListing(_ cache: any SMBBlockLevelReadCache, path: String) async -> [SMBDirectory.Entry]? {
        let request = SMBCache.RequestID()
        let answer = await cache.retrieveDirectoryListing(path: path, request: request)
        await cache.requestEnded(request)
        return answer
    }

    /// Has the cache learn that `path` is a regular file holding `contents`, then hands it those bytes as if
    /// downloaded.
    static func cacheFile(
        _ cache: any SMBBlockLevelReadCache,
        path: String,
        contents: Data,
        modificationTime: UInt64 = 1000
    ) async {
        await stat(cache, file(size: UInt64(contents.count), modificationTime: modificationTime), path: path)
        await download(cache, contents, path: path)
    }

    /// A cache without a control connection.
    static func makeCache(
        byteBudget: FileSize = 1024 * 1024,
        maximumFileSize: UInt64? = nil,
        keepsUploads: Bool = true,
        metadata: SMBReferenceCache.MetadataPolicy = .neverAnswer,
        pathMatching: SMBReferenceCache.PathMatching = .exact
    ) -> SMBReferenceCache {
        .init(
            storage: SMBCache.InMemoryStorage(byteBudget: byteBudget, maximumFileSize: maximumFileSize),
            configuration: .init(keepsUploads: keepsUploads, metadata: metadata, pathMatching: pathMatching)
        )
    }

    /// A cache whose trust policy needs a control connection it does not have, as one whose connection is lost.
    static func uncheckableCache(
        _ policy: SMBReferenceCache.TrustPolicy,
        revalidationInterval: TimeInterval?
    ) -> SMBReferenceCache {
        .init(
            checkedConfiguration: .init(trustPolicy: policy, revalidationInterval: revalidationInterval),
            storage: SMBCache.InMemoryStorage(),
            control: nil
        )
    }
}

// MARK: Invariants

/// What was worked out about a cache when its invariants were last checked, so that a test can check them after every
/// call: most calls change little of what the checks look at.
///
/// It only saves working out the same thing twice, and lets nothing through unchecked. Where a path is filed depends on
/// nothing but the path and the cache's configuration, and how many items an index holds on nothing but the index.
struct CheckedState {
    /// Where tracked files were found rightly filed, by key.
    private var locations: [String: (key: String, path: String, equivalenceKey: String)] = [:]

    /// The indexes last counted.
    private var fileTree = CountedIndex()
    private var equivalents = CountedIndex()

    private struct CountedIndex {
        var index = PathIndex()
        var count = 0

        /// How many items can be reached from the root of `current`.
        mutating func count(of current: PathIndex) -> Int {
            // Comparing with a copy costs nothing until one of the two changes.
            if current != index {
                index = current
                count = current.items(atOrUnder: CachePath.root).count
            }
            return count
        }
    }

    mutating func fileTreeCount(_ index: PathIndex) -> Int {
        fileTree.count(of: index)
    }

    mutating func equivalentsCount(_ index: PathIndex) -> Int {
        equivalents.count(of: index)
    }

    /// Whether these very bytes were found right before.
    func contains(key: String, path: String, equivalenceKey: String) -> Bool {
        guard let known = locations[key] else {
            return false
        }
        // `==` takes two Unicode normalizations of a name for the same.
        return Self.sameBytes(known.key, key) && Self.sameBytes(known.path, path)
            && Self.sameBytes(known.equivalenceKey, equivalenceKey)
    }

    mutating func insert(key: String, path: String, equivalenceKey: String) {
        locations[key] = (key, path, equivalenceKey)
    }

    /// `CachePath.sameBytes(_:_:)` without its generic code, which is slow in a debug build.
    private static func sameBytes(_ first: String, _ second: String) -> Bool {
        var first = first
        var second = second
        return first.withUTF8 { first in
            second.withUTF8 { second in
                first.count == second.count
                    && (first.isEmpty || memcmp(first.baseAddress!, second.baseAddress!, first.count) == 0)
            }
        }
    }
}

extension FileBlocks {
    /// What is wrong with the runs, whatever was stored before: nothing, unless there is a bug.
    func invariantViolations() -> [String] {
        var violations: [String] = []
        var total = 0
        var previousEnd: UInt64?

        for segment in segments {
            total += segment.bytes.count
            if segment.bytes.isEmpty {
                violations.append("an empty run at \(segment.start)")
            }
            if segment.bytes.startIndex != 0 {
                violations.append("the run at \(segment.start) is indexed from \(segment.bytes.startIndex), not zero")
            }
            if let previousEnd, segment.start <= previousEnd {
                violations.append("the run at \(segment.start) overlaps or touches the one ending at \(previousEnd)")
            }
            previousEnd = segment.end
        }

        if total != byteCount {
            violations.append("byteCount is \(byteCount), the runs hold \(total)")
        }

        return violations
    }
}

extension SMBReferenceCache {
    /// Hands over a stat, as the connection does: under `request`, or, for `nil`, as the stat of an open file, under a
    /// request of its own that begins just before.
    func storeStat(_ result: SMBStat?, path: String, request: SMBCache.RequestID?) async {
        if let request {
            await storeStat(result, path: path, request: request)
            return
        }

        let own = SMBCache.RequestID()
        await beginRequest(own)
        await storeStat(result, path: path, request: own)
        await requestEnded(own)
    }

    /// What is wrong with the cache's state between two calls, whatever was called before: nothing, unless there is a
    /// bug.
    func invariantViolations() -> [String] {
        var checked = CheckedState()
        return invariantViolations(checked: &checked)
    }

    /// What is wrong with the cache's state, as ``invariantViolations()``, for a test that asks after every call.
    ///
    /// - Parameter checked: What the checks before this one worked out. Always the same one for one cache, and never
    /// one that served another.
    func invariantViolations(checked: inout CheckedState) -> [String] {
        var violations: [String] = []
        var identifiers = Set<SMBCache.FileID>()

        for (key, entry) in files {
            let ranges = storage.ranges(of: entry.id)
            if let blocks = memoryStorage.blocks(of: entry.id) {
                let broken = blocks.invariantViolations()
                if !broken.isEmpty {
                    violations += broken.map { "\(key): \($0)" }
                }
            }

            if !identifiers.insert(entry.id).inserted {
                violations.append("\(key): entry id \(entry.id) is used twice")
            }
            if let size = entry.knownSize, let last = ranges.last, last.upperBound > size {
                violations.append("\(key): holds bytes up to \(last.upperBound), past the known size \(size)")
            }
            if entry.isTooLarge, !ranges.isEmpty {
                violations.append("\(key): holds bytes though the storage could not hold the file")
            }
            if entry.lastUsed > tick {
                violations.append("\(key): last used at \(entry.lastUsed), after the clock \(tick)")
            }
            if !configuration.keepsUploads, !entry.uploaded.isEmpty {
                violations.append("\(key): tracks written ranges though uploads are not kept")
            }
            var previousUpper: UInt64?
            for range in entry.uploaded {
                if range.isEmpty || previousUpper.map({ range.lowerBound <= $0 }) == true {
                    violations.append("\(key): the written ranges \(entry.uploaded) are not sorted and merged")
                    break
                }
                previousUpper = range.upperBound
            }

            // The entry is filed where its path says.
            if !checked.contains(key: key, path: entry.path, equivalenceKey: entry.equivalenceKey) {
                let location = locate(normalized: entry.path)
                let isKeyRight = CachePath.sameBytes(location.key, key)
                let isPathNormalized = CachePath.sameBytes(CachePath.normalize(entry.path), entry.path)
                let isEquivalenceKeyRight = entry.equivalenceKey == location.equivalenceKey

                if !isKeyRight {
                    violations.append("\(key): filed under another key than its path \(entry.path) has")
                }
                if !isPathNormalized {
                    violations.append("\(key): the path \(entry.path) is not normalized")
                }
                if !isEquivalenceKeyRight {
                    violations.append("\(key): equivalence key \(entry.equivalenceKey), its path has another")
                }
                if isKeyRight, isPathNormalized, isEquivalenceKeyRight {
                    checked.insert(key: key, path: entry.path, equivalenceKey: entry.equivalenceKey)
                }
            }
            let filed = fileTree.items(at: key)
            if filed.count != 1 || !filed.contains(key) {
                violations.append("\(key): the file tree holds \(filed) at the key")
            }
            if !equivalents.items(at: entry.equivalenceKey).contains(key) {
                violations.append("\(key): not filed under its equivalence key")
            }
        }

        // Every tracked file was found at its place in both indexes above: with as many items as files, neither holds
        // anything else, nor loses one on the way down from the root.
        let filedCount = checked.fileTreeCount(fileTree)
        if filedCount != files.count {
            violations.append("the file tree holds \(filedCount) keys, \(files.count) files are tracked")
        }
        let equivalentCount = checked.equivalentsCount(equivalents)
        if equivalentCount != files.count {
            violations.append("the equivalence index holds \(equivalentCount) keys, \(files.count) files are tracked")
        }

        let orphans = memoryStorage.storedFiles.subtracting(identifiers)
        if !orphans.isEmpty {
            violations.append("the storage holds bytes of \(orphans.count) files the cache no longer tracks")
        }
        violations += memoryStorage.invariantViolations()
        if files.count > Self.entryLimit {
            violations.append("\(files.count) files tracked, over the limit")
        }
        if stats.count > Self.metadataLimit || listings.count > Self.metadataLimit {
            violations.append("\(stats.count) stats and \(listings.count) listings stored, over the limit")
        }
        if requests.count > RequestLog.limit {
            violations.append("\(requests.count) requests remembered, over the limit")
        }
        if case .neverAnswer = configuration.metadata, !stats.isEmpty || !listings.isEmpty {
            violations.append("stats or listings stored though the cache never answers them")
        }

        return violations
    }

    /// Tracks `count` files under `directory`, each from a stat of its own, without leaving the actor in between.
    func trackFiles(under directory: String, count: Int, size: UInt64 = 10) async {
        for index in 0 ..< count {
            await storeStat(CacheFuzz.file(size: size), path: "\(directory)/file\(index)", request: nil)
        }
    }

    /// The size the cache believes the file at `path` has.
    func knownSize(path: String) -> UInt64? {
        files[locate(path).key]?.knownSize
    }

    /// The paths of the tracked files, sorted.
    var trackedPaths: [String] {
        files.values.map(\.path).sorted()
    }

    /// The cached bytes of the file at the key `key`, by position.
    func cachedBytes(key: String) -> [UInt64: UInt8] {
        var result: [UInt64: UInt8] = [:]
        for segment in files[key].flatMap({ memoryStorage.blocks(of: $0.id) })?.segments ?? [] {
            for (index, byte) in segment.bytes.enumerated() {
                result[segment.start + UInt64(index)] = byte
            }
        }
        return result
    }

    /// The cache's storage, which the tests make in memory.
    var memoryStorage: SMBCache.InMemoryStorage {
        storage as! SMBCache.InMemoryStorage
    }

    /// Bytes the cache's storage holds.
    var storedByteCount: FileSize {
        memoryStorage.byteCount
    }

    /// Relieves memory pressure the way the system's warnings do: the storage drops bytes, and the cache drops its
    /// stats and listings when memory is critical.
    func relieveMemoryPressure(critical: Bool) {
        memoryStorage.relieveMemoryPressure(critical: critical)
        if critical {
            relieveMemoryPressure()
        }
    }
}

extension SMBCache.InMemoryStorage {
    /// What is wrong with the storage's bookkeeping: nothing, unless there is a bug.
    func invariantViolations() -> [String] {
        var violations: [String] = []
        var held: FileSize = 0
        for file in storedFiles {
            guard let blocks = blocks(of: file) else {
                continue
            }
            held += blocks.byteCount
            if blocks.isEmpty {
                violations.append("the storage keeps \(file) without bytes")
            }
            violations += blocks.invariantViolations()
        }
        if held != byteCount {
            violations.append("the storage counts \(byteCount) bytes, its files hold \(held)")
        }
        if byteCount > byteBudget {
            violations.append("\(byteCount) bytes stored, over the budget of \(byteBudget)")
        }
        return violations
    }
}
