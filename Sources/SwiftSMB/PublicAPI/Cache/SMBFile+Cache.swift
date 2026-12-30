#if canImport(Android)
    import Android
#endif
import Foundation

// MARK: Cache reports

extension SMBFile {
    /// Whether what the cache holds for the file's path is about what this handle reads and writes.
    ///
    /// The cache knows the contents of the file at a path. A named stream is something else, and a file that others may
    /// rename or replace while it is open can leave its path without the cache learning about it. Such a handle neither
    /// asks the cache nor hands it anything, but a change through it still invalidates the path.
    var isCacheable: Bool {
        stream == nil && !sharing.contains(.delete)
    }

    /// Whether reads consult the cache: the file uses one, and was opened for reading. A file not opened for reading
    /// fails its reads at the server, whatever the cache holds.
    var consultsCache: Bool {
        isCacheable && cacheAttachment != nil && registration != nil && flags.contains(.read)
    }

    /// The path the file reports to the cache under, which follows renames through the connection and its forks, or
    /// `nil` when the file uses no cache or stopped reporting: it closed, or was deleted or replaced while open.
    var cachePath: String? {
        registration.flatMap { cacheAttachment?.openFiles.path(of: $0) }
    }

    /// The changes counted against the file so far, taken before a server call whose answer the file reports, or `nil`
    /// when it reports nothing; see ``OpenFileRegistry``.
    var changeSnapshot: OpenFileRegistry.ChangeCounts? {
        registration.flatMap { cacheAttachment?.openFiles.changeCounts(of: $0) }
    }

    /// Hands the cache a report about the file, under the path it has now.
    ///
    /// A rename or a delete of the file through the connection or a fork can overlap the report, which may then land
    /// under a path the file has left. Another change at the file's path, reported through the connection or a fork
    /// after `snapshot` was taken, can make the report describe the file as it was before that change. The paths the
    /// report may have reached wrongly either way are invalidated afterwards.
    ///
    /// A change through a file that stopped reporting is reported as invalidations of the paths it may still be at.
    ///
    /// - Parameters:
    ///   - kind: What the report is about.
    ///   - snapshot: ``changeSnapshot`` before the server call the report is about, or `nil` for a report about no
    /// server answer.
    ///   - range: For a write, the bytes it wrote, or `nil` when the server decides where they land.
    ///   - body: Makes the report, given the cache and the path.
    nonisolated(nonsending) func report(
        _ kind: OpenFileRegistry.ReportKind,
        since snapshot: OpenFileRegistry.ChangeCounts? = nil,
        range: Range<FileOffset>? = nil,
        _ body: (any SMBBlockLevelReadCache, String) async -> Void
    ) async {
        guard let cacheAttachment, let registration,
              let ticket = cacheAttachment.openFiles.beginReport(registration, kind, since: snapshot, range: range) else {
            return
        }

        if ticket.reports {
            await body(cacheAttachment.cache, ticket.path)
        }
        else {
            await cacheAttachment.invalidate(ticket.paths)
        }
        await endReport(ticket)
    }

    /// Ends a report of the file, invalidating the paths a rename, a delete, or another change that overlapped it may
    /// have left wrong.
    func endReport(_ ticket: OpenFileRegistry.ReportTicket) async {
        guard let cacheAttachment, let registration else {
            return
        }
        await cacheAttachment.invalidate(cacheAttachment.openFiles.endReport(registration, ticket))
    }

    /// Reports that the file's contents or metadata changed through the handle, or may have.
    func reportContentsChange() async {
        // Counted as a change, so reports of the file that it overlapped are invalidated too.
        await report(.attributes) { cache, path in
            await cache.invalidate(path: path)
        }
    }

    /// Runs a call that changes the contents or the metadata of the file, and reports the change.
    func changingContents(
        operation: String,
        _ body: (Bridge.Context, Bridge.FileHandle) async throws -> Void
    ) async throws {
        try await connection.withOperation {
            let context = try connection.requireContext()
            let handle = try requireHandle()
            try context.requireWritable(operation: operation)
            do {
                try await body(context, handle)
            }
            catch {
                // The change may have reached the server anyway.
                await reportContentsChange()
                throw error
            }
            await reportContentsChange()
        }
    }

    /// Hands the cache the bytes a write acknowledged, after invalidating the file when bytes the server did not
    /// acknowledge may still have reached it. Appends report only how many bytes they appended.
    ///
    /// - Parameters:
    ///   - data: The bytes the write was given.
    ///   - offset: Where the write started in the file, or `nil` when it appends or the file uses no cache.
    ///   - appends: Whether the server decided where the bytes landed.
    ///   - acknowledged: Bytes the server acknowledged, from the start of `data`.
    ///   - inFlight: Bytes after those, handed to a call that failed, which may have reached the file.
    ///   - snapshot: ``changeSnapshot`` before the write began.
    func reportWrite(
        _ data: Data,
        at offset: FileOffset?,
        appends: Bool,
        acknowledged: Int,
        inFlight: Int,
        since snapshot: OpenFileRegistry.ChangeCounts?
    ) async {
        guard cacheAttachment != nil, acknowledged > 0 || inFlight > 0 else {
            return
        }
        guard isCacheable else {
            await reportContentsChange()
            return
        }

        // The bytes the write may have reached: unknown for an append, where the server decides.
        let reach = FileSize(acknowledged + inFlight)
        let range: Range<FileOffset>? = if appends {
            nil
        }
        else if let offset {
            offset.addingReportingOverflow(reach).overflow ? offset ..< .max : offset ..< offset + reach
        }
        else {
            0 ..< .max
        }

        await report(.write, since: snapshot, range: range) { cache, path in
            if appends {
                // The server decides where the bytes land, so their offset is unknown, while the bytes already in the
                // file stay as they were.
                await cache.didAppend(path: path, byteCount: FileSize(acknowledged))
                return
            }

            // Bytes the server did not acknowledge may land over whatever the cache holds for their range.
            if inFlight > 0 {
                await cache.invalidate(path: path)
            }

            // Acknowledged bytes are in the file whatever went wrong after them.
            if acknowledged > 0, let offset {
                let start = data.startIndex
                await cache.storeBlock(
                    data.subdata(in: start ..< start + acknowledged),
                    path: path,
                    offset: offset,
                    source: .upload,
                    request: nil
                )
            }
        }
    }
}

// MARK: Reads

extension SMBFile {
    /// Reads up to `upTo` bytes starting at `offset`: what the cache has from there on, then the rest from the server,
    /// handing those bytes to the cache. Reads from the server only when the file does not consult the cache.
    ///
    /// - Returns: The bytes read, shorter than `upTo` at the end of the file.
    func readThroughCache(
        upTo: FileSize,
        at offset: FileOffset,
        chunkSize: FileSize,
        context: Bridge.Context,
        handle: Bridge.FileHandle
    ) async throws -> Data {
        // A rename or a delete of the file while the read is on its way can leave its bytes under a path it has left.
        guard consultsCache, let cacheAttachment, let registration,
              let ticket = cacheAttachment.openFiles.beginReport(registration, .read, since: nil) else {
            return try await readFromServer(
                upTo: upTo,
                at: offset,
                chunkSize: chunkSize,
                context: context,
                handle: handle
            )
        }

        // The bytes read are held in a `Data`, so there are never more of them than `Int` can count.
        let upTo = min(upTo, FileSize(Int.max))
        let cache = cacheAttachment.cache
        let openFiles = cacheAttachment.openFiles
        let result: Result<Data, any Error>
        do {
            result = try await .success(connection.withCacheRequest(on: cache) { request in
                let path = ticket.path
                var cached = await cache.retrieveBlock(path: path, offset: offset, upTo: upTo, request: request)
                    .map { Data($0.prefix(Int(upTo))) } ?? Data()

                // The cache answered for what the path leads to. Renamed or deleted since the read began, the file may
                // no longer be there: its bytes come from the server then, and do not go to the cache.
                let isCurrent = openFiles.isCurrent(registration, ticket)
                if !isCurrent {
                    cached = Data()
                }

                let (resume, overflow) = offset.addingReportingOverflow(FileOffset(cached.count))
                guard FileSize(cached.count) < upTo, !overflow else {
                    return cached
                }

                let fetched = try await readFromServer(
                    upTo: upTo - FileSize(cached.count),
                    at: resume,
                    chunkSize: chunkSize,
                    context: context,
                    handle: handle
                )
                if isCurrent, !fetched.isEmpty {
                    await cache.storeBlock(fetched, path: path, offset: resume, source: .download, request: request)
                }
                return cached + fetched
            })
        }
        catch {
            result = .failure(error)
        }

        await endReport(ticket)
        return try result.get()
    }

    /// Reads up to `upTo` bytes, or to the end of the file when `nil`, from the file's current offset through the
    /// cache, then moves the offset past them. A read that fails leaves the offset where it was.
    func readAtPositionThroughCache(
        upTo: FileSize?,
        chunkSize: FileSize,
        context: Bridge.Context,
        handle: Bridge.FileHandle
    ) async throws -> Data {
        let start = try await Bridge.seek(context: context, file: handle, offset: 0, whence: SEEK_CUR)
        let data = try await readThroughCache(
            upTo: upTo ?? .max,
            at: start,
            chunkSize: chunkSize,
            context: context,
            handle: handle
        )
        if !data.isEmpty {
            // The last position the bridge can seek to.
            let maximumPosition = FileOffset(Int64.max)
            let end = start.addingReportingOverflow(FileOffset(data.count))
            _ = try await Bridge.seek(
                context: context,
                file: handle,
                offset: end.overflow ? maximumPosition : min(end.partialValue, maximumPosition),
                whence: SEEK_SET
            )
        }
        return data
    }
}

// MARK: Metadata

extension SMBFile {
    /// Stats the open file on the server and, when the file uses a cache, hands the cache the result in a request of
    /// its own, so the cache can refuse it if anything changed at the file's path since it began.
    func statReportingToCache(context: Bridge.Context, handle: Bridge.FileHandle) async throws -> SMBStat {
        guard isCacheable, let cache = cacheAttachment?.cache, changeSnapshot != nil else {
            return try await SMBStat(Bridge.fileStatistics(context: context, file: handle))
        }

        return try await connection.withCacheRequest(on: cache) { request in
            await cache.beginRequest(request)
            let snapshot = changeSnapshot
            let stat = try await SMBStat(Bridge.fileStatistics(context: context, file: handle))

            await report(.stat, since: snapshot) { cache, path in
                await Self.store(stat, of: handle, in: cache, path: path, request: request)
            }
            return stat
        }
    }

    /// Hands `cache` a stat of the open file. A stat by path shows the same, unless the client followed a link at the
    /// end of the path to open the file: it shows the link then.
    private static func store(
        _ stat: SMBStat,
        of handle: Bridge.FileHandle,
        in cache: any SMBBlockLevelReadCache,
        path: String,
        request: SMBCache.RequestID
    ) async {
        if handle.isLinkTarget {
            await cache.storeLinkTargetStat(stat, path: path, request: request)
        }
        else {
            await cache.storeStat(stat, path: path, request: request)
        }
    }

    /// Hands the cache the metadata of a file just opened for reading, so it can tell whether the blocks it holds are
    /// of the file now at the path. A failure is ignored: the cache never makes an open fail.
    func reportMetadataAfterOpen() async {
        guard consultsCache else {
            return
        }
        _ = try? await stat
    }
}

// MARK: Closing

extension SMBFile {
    /// Closes `handle`, taken from the file, and reports the file's final metadata to the cache when the file was
    /// written: the written blocks belong to the file as it is then. When that stat is skipped, because the connection
    /// is closed, or fails, the file is invalidated instead.
    func closeReportingToCache(_ handle: Bridge.FileHandle) async throws {
        let wroteToFile = protectedWroteToFile.current
        let cache = cacheAttachment?.cache

        // The final stat of a written file is a request of its own, so the cache can refuse it if anything changed at
        // the file's path since it began.
        let request: SMBCache.RequestID? = if isCacheable, cache != nil, wroteToFile, changeSnapshot != nil {
            SMBCache.RequestID()
        }
        else {
            nil
        }
        if let cache, let request {
            await cache.beginRequest(request)
        }
        let snapshot = changeSnapshot

        var finalStat: SMBStat?
        var failure: any Error?
        await SMBMisuseScope.$assertsOnMisuse.withValue(false) {
            do {
                guard let context = connection.currentLiveContext() else {
                    return
                }
                if request != nil {
                    finalStat = try? await finalMetadata(context: context, handle: handle)
                }
                try await Bridge.close(context: context, file: handle)
                failure = nil
            }
            catch SMBMisuseError.clientUsedAfterClosing {
                failure = nil
            }
            catch {
                failure = error
            }
        }

        if wroteToFile {
            if let finalStat, let request {
                await report(.stat, since: snapshot) { cache, path in
                    await Self.store(finalStat, of: handle, in: cache, path: path, request: request)
                }
            }
            else {
                // Without the final metadata, the cache cannot tell which version the written blocks belong to.
                await report(.invalidation) { cache, path in
                    await cache.invalidate(path: path)
                }
            }
        }

        if let cache, let request {
            await cache.requestEnded(request)
        }
        if let registration {
            cacheAttachment?.openFiles.unregister(registration)
        }

        if let failure {
            throw failure
        }
    }

    /// The metadata of the file before it closes.
    ///
    /// Servers refuse to stat a handle opened only for writing, since it lacks the right to read attributes, so such a
    /// file is stat'ed by the path it reports under. The registry tells whether that path still led to the file: a
    /// rename or a delete of it while the stat is on its way makes the report invalidate instead.
    private func finalMetadata(context: Bridge.Context, handle: Bridge.FileHandle) async throws -> SMBStat? {
        guard !flags.contains(.read) else {
            return try await SMBStat(Bridge.fileStatistics(context: context, file: handle))
        }
        guard let path = cachePath else {
            return nil
        }
        return try await SMBStat(Bridge.fileStatistics(context: context, path: path))
    }

    /// Forgets the file in the registry when it is released without being closed, and invalidates it if it was written,
    /// since its final metadata never reaches the cache.
    func abandonCacheReportsInBackground() {
        guard let cacheAttachment, let registration else {
            return
        }

        let path = protectedWroteToFile.current ? cacheAttachment.openFiles.path(of: registration) : nil
        cacheAttachment.openFiles.unregister(registration)
        if let path {
            let cache = cacheAttachment.cache
            Task {
                await cache.invalidate(path: path)
            }
        }
    }
}
