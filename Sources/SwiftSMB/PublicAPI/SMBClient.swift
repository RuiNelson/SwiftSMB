#if canImport(Android)
    import Android
#endif
import Dispatch
import Foundation
import PathWorks

/// An open connection to an SMB share.
///
/// A connection owns the underlying `libsmb2` context and provides methods for file, directory, and metadata
/// operations on a single connected share.
///
/// Operations on one connection run one at a time, in the order they were requested, on a queue owned by the
/// connection. Use separate connections to run operations in parallel.
public final class SMBClient: SMBClientProtocol, SMBClientWithCache, CustomDebugStringConvertible {
    /// Tells this client apart from any other.
    public let id = Foundation.UUID()

    /// The server this connection is attached to.
    public let server: SMBLocation

    /// The connected share name.
    public let share: String

    /// The configuration used to create the connection.
    public let configuration: SMBConfiguration

    /// The credentials used to connect, kept so ``fork()`` can authenticate another connection.
    private let credentials: SMBCredentials?

    /// The maximum read size negotiated when connecting. It does not change afterwards.
    private let negotiatedMaxReadSize: FileSize

    /// The maximum write size negotiated when connecting. It does not change afterwards.
    private let negotiatedMaxWriteSize: FileSize

    private let protectedContext = ProtectedHandle<Bridge.Context>(
        label: "com.ruinelson.SwiftSMB.SMBClient.context"
    )
    /// Admission and completion tracking for complete public operations.
    let protectedOperations = Protected(
        SMBConnectionOperations(),
        label: "com.ruinelson.SwiftSMB.SMBClient.operations"
    )
    /// Active notification watchers that must be cancelled before context teardown.
    let protectedNotifyWatchers = Protected<[UUID: SMBNotifyWatcherState]>(
        [:],
        label: "com.ruinelson.SwiftSMB.SMBClient.notifyWatchers"
    )
    /// The keep-alive started with ``startKeepAlive(_:)``, which must stop before context teardown.
    let protectedKeepAlive = Protected(
        SMBKeepAliveRegistry(),
        label: "com.ruinelson.SwiftSMB.SMBClient.keepAlive"
    )
    /// The command timeout in force on the context, kept here so it can be read without waiting on the context
    /// queue. Every change to the context's timeout goes through it.
    let protectedCommandTimeout: Protected<SMBCommandTimeout>
    /// Routes the oplock and lease breaks of the context to the files they name.
    let opLockBreakRouter = SMBOpLockBreakRouter()
    /// The cache attached with ``attachCache(_:)``, or `nil`.
    let protectedCacheAttachment = Protected<SMBCacheAttachment?>(
        nil,
        label: "com.ruinelson.SwiftSMB.SMBClient.cacheAttachment"
    )

    /// The live bridge context, if the connection is still open.
    private var context: Bridge.Context? {
        get {
            protectedContext.current
        }
        set {
            protectedContext.current = newValue
        }
    }

    /// Whether the client is closed, by ``close()`` or because the connection broke.
    public var closed: Bool {
        context?.isAlive != true
    }

    /// The negotiated SMB dialect, as a known dialect case.
    ///
    /// - Throws: ``SMBError`` if the connection is already closed.
    public var negotiatedDialect: SMBNegotiatedDialect {
        get async throws {
            try await self.withOperation {
                let context = try requireContext()
                return try await SMBNegotiatedDialect(rawValue: Bridge.dialect(context: context).rawValue)
            }
        }
    }

    /// The GUID that uniquely identifies the connected SMB server.
    ///
    /// The value is returned as Foundation's native `UUID` type. SMB wire byte order is normalized before the UUID
    /// is constructed.
    ///
    /// - Throws: ``SMBError`` if the connection is already closed.
    public var serverGUID: UUID {
        get async throws {
            try await self.withOperation {
                let context = try requireContext()
                return try await Bridge.serverGUID(context: context)
            }
        }
    }

    /// The SMB session identifier.
    ///
    /// - Throws: ``SMBError`` if the connection is closed or the session ID cannot be retrieved.
    public var sessionID: UInt64 {
        get async throws {
            try await self.withOperation {
                let context = try requireContext()
                return try await Bridge.sessionID(context: context)
            }
        }
    }

    /// The maximum read size advertised by the connected server.
    ///
    /// The value is negotiated when connecting and does not change afterwards.
    ///
    /// - Throws: ``SMBError`` if the connection is already closed.
    public var maxReadSize: FileSize {
        get async throws {
            try await self.withOperation {
                _ = try requireContext()
                return negotiatedMaxReadSize
            }
        }
    }

    /// The maximum write size advertised by the connected server.
    ///
    /// The value is negotiated when connecting and does not change afterwards.
    ///
    /// - Throws: ``SMBError`` if the connection is already closed.
    public var maxWriteSize: FileSize {
        get async throws {
            try await self.withOperation {
                _ = try requireContext()
                return negotiatedMaxWriteSize
            }
        }
    }

    // MARK: Lifecycle

    /// Creates a connection around an already connected bridge context and its negotiated transfer limits.
    init(
        server: SMBLocation,
        share: String,
        configuration: SMBConfiguration,
        credentials: SMBCredentials?,
        context: Bridge.Context,
        maxReadSize: FileSize,
        maxWriteSize: FileSize
    ) {
        self.server = server
        self.share = share
        self.configuration = configuration
        self.credentials = credentials
        negotiatedMaxReadSize = maxReadSize
        negotiatedMaxWriteSize = maxWriteSize
        // `SMBClient.configure(_:with:)` applied this value to the context, or left libsmb2's default of 0.
        protectedCommandTimeout = Protected(
            SMBCommandTimeout(seconds: configuration.timeout ?? 0),
            label: "com.ruinelson.SwiftSMB.SMBClient.commandTimeout"
        )
        self.context = context
    }

    deinit {
        // `deinit` cannot await. Watcher cleanup and teardown are enqueued on the context queue in this order.
        let resources = takeContextAndNotifyWatchers()
        opLockBreakRouter.shutDown()
        for watcher in resources.watchers {
            watcher.releaseResourcesInBackground()
        }
        if let context = resources.context {
            Bridge.teardownInBackground(context: context)
        }
    }

    /// Disconnects from the share and destroys the underlying context.
    ///
    /// Active directory watchers are cancelled first. An attached cache is detached, but a connection the cache
    /// holds of its own stays connected. Calling this method more than once is allowed. After disconnection,
    /// operations on this connection or handles created from it throw
    /// ``SMBError/operationRequestedAfterConnectionClosed``.
    ///
    /// - Throws: ``SMBError`` if the server reports a disconnection error.
    public func close() async throws {
        let resources = takeContextAndNotifyWatchers()
        opLockBreakRouter.shutDown()
        // After the context is gone, so that `attachCache(_:)` cannot attach a cache again.
        detachCache()
        guard let context = resources.context else { return }
        for watcher in resources.watchers {
            await watcher.cancelAndWait()
        }
        try await Bridge.shutdown(context: context)
    }

    /// Disconnects from the share after waiting for in-flight operations to complete.
    ///
    /// Operations already requested on this connection (file reads, writes, directory listings, metadata queries,
    /// etc.) finish before the share is disconnected.
    ///
    /// Once graceful disconnection begins, new operations throw
    /// ``SMBError/operationRequestedAfterConnectionClosed``. Nested work and cleanup belonging to an admitted
    /// operation can continue until that operation finishes. An explicit ``close()`` takes precedence and can
    /// interrupt the operations being drained. An attached cache stays attached while they drain, and is detached
    /// when the share is disconnected.
    ///
    /// Calling this method more than once is allowed.
    ///
    /// - Throws: ``SMBError`` if the server reports a disconnection error.
    public func closeGracefully() async throws {
        await drainOperations()
        if let context {
            await Bridge.waitForPendingOperations(context: context)
        }
        try await close()
    }

    /// Opens another connection to the same share.
    ///
    /// The new connection has its own SMB session, so operations on it run in parallel with operations on this
    /// connection, and each connection is disconnected independently. It authenticates with the credentials this
    /// connection was opened with and uses its ``configuration``, except for two values that follow what is in
    /// effect on this connection rather than what was configured:
    ///
    /// - ``SMBConfiguration/transferBlockSize`` is the larger of ``acceptedReadBlockSize`` and
    /// ``acceptedWriteBlockSize``. Each direction is still clamped to the server maximum, so the new connection
    /// reads and writes in the same blocks as this one.
    /// - ``SMBConfiguration/timeout`` is the command timeout you chose: the configured one, or the one set with
    /// ``setTimeout(_:)``. A timeout the keep-alive imposed is not inherited (see ``startKeepAlive(_:)``), since it
    /// is also the new connection's connection timeout; the new connection has no keep-alive.
    ///
    /// The dialect and the other negotiation options are negotiated again from the configured preferences.
    ///
    /// A cache attached with ``attachCache(_:)`` when this method is called is attached to the new connection too,
    /// which shares it with this one: renames and deletes through either connection reach the files the other has
    /// open with that cache. To run operations without the cache, detach it from the new connection.
    ///
    /// - Returns: A new connection to ``share``.
    /// - Throws: ``SMBError`` if this connection is closed or the new connection cannot be established.
    public func fork() async throws -> SMBClient {
        try await self.withOperation {
            _ = try requireContext()
            let cacheAttachment = cacheAttachment
            var configuration = configuration

            // `nil` and `0` both disable command timeouts, so an unchanged timeout keeps its configured form. A
            // timeout the keep-alive imposed is left out: it would also bound the new connection's connect (1-2 s),
            // and the fork has no keep-alive.
            let timeout = protectedCommandTimeout.current.chosenByUser
            if timeout != configuration.timeout ?? 0 {
                configuration.timeout = timeout
            }

            // An invalid block size or server maximum leaves the configured value, which then fails transfers on
            // the new connection just as it does on this one.
            let readBlockSize = try? await acceptedReadBlockSize()
            let writeBlockSize = try? await acceptedWriteBlockSize()
            if let blockSize = [readBlockSize, writeBlockSize].compactMap(\.self).max() {
                configuration.transferBlockSize = blockSize
            }

            let forked = try await SMBClient(
                server,
                share: share,
                credentials: credentials,
                configuration: configuration
            )
            // The same attachment, not a new one, so both connections share its registry of open files.
            forked.protectedCacheAttachment.current = cacheAttachment
            return forked
        }
    }

    /// The round-trip time of an SMB echo request, in seconds.
    ///
    /// Each access sends a request, so it also tells whether the server still answers.
    ///
    /// - Throws: ``SMBError`` if the connection is closed or the echo request fails.
    public var latency: TimeInterval {
        get async throws {
            try await self.withOperation {
                let context = try requireContext()
                let start = DispatchTime.now()
                try await Bridge.echo(context: context)
                let end = DispatchTime.now()
                return Double(end.uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000_000
            }
        }
    }

    /// Sets the command timeout for subsequent operations on this connection.
    ///
    /// Commands that exceed the timeout are aborted by `libsmb2` with an I/O timeout status. Pass `0` to disable
    /// command timeouts. Negative values are treated as `0`; values larger than `Int32.max` are clamped.
    ///
    /// The value replaces a command timeout that ``startKeepAlive(_:)`` imposed, and the keep-alive no longer
    /// removes it when it stops. Passing `0` while a keep-alive runs removes the protection that timeout gave: an
    /// echo to a server that no longer answers can then hold the connection, and a ``close()`` behind it,
    /// until the operating system gives up on the TCP connection. A later ``startKeepAlive(_:)`` imposes a timeout
    /// again over that `0`.
    ///
    /// The command timeout is also how long a blocking ``SMBFile/lock(_:nonBlocking:range:)``
    /// waits; `0` lets it wait indefinitely.
    ///
    /// - Parameter timeout: The timeout interval, in seconds.
    /// - Throws: ``SMBError`` if the connection is already closed.
    public func setTimeout(_ timeout: Int) async throws {
        try await self.withOperation {
            let context = try requireContext()
            protectedCommandTimeout.withLock { $0.setByUser(Int(Int32(clamping: max(timeout, 0)))) }
            let commandTimeout = protectedCommandTimeout
            try await Bridge.setTimeout(context: context) { commandTimeout.current.seconds }
        }
    }

    /// The command timeout in force on the context, in seconds; `0` when there is none. Read without the queue.
    var commandTimeoutSeconds: Int {
        protectedCommandTimeout.current.seconds
    }

    /// Sets the owner, group, or discretionary access-control list for an item.
    ///
    /// Only non-`nil` descriptor components are sent. Supplying an empty access-control list sets an empty DACL; it
    /// does not leave the existing DACL unchanged.
    ///
    /// - Parameters:
    ///   - descriptor: The security descriptor components to update.
    ///   - path: The path to the item, relative to the share root.
    /// - Throws: ``SMBError`` if the connection is closed, the descriptor is invalid, or the server rejects the
    /// security update.
    public func setSecurityDescriptor(_ descriptor: SMBSecurityDescriptor, path: String) async throws {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: .smbClientSetSecurityDescriptor)
            let context = try requireContext()
            try await reportingChange(at: [path], to: cacheAttachment, removing: false) {
                try await Bridge.setSecurityDescriptor(
                    context: context,
                    path: path,
                    descriptor: descriptor.bridgeValue
                )
            }
        }
    }

    // MARK: Handles

    /// Opens a file on the connected share.
    ///
    /// The file keeps the cache attached with ``attachCache(_:)`` when it is opened until it closes. While a cache
    /// is attached, opening a file for reading also stats it, one more round trip, so the cache can tell whether
    /// the blocks it holds belong to the file now at `path`.
    ///
    /// - Parameters:
    ///   - flags: What to open the file for, and whether to create or truncate it.
    ///   - path: The path to the file, relative to the share root.
    ///   - opLock: The opportunistic lock level to request, or ``SMBOpLock/none`` for no oplock.
    /// - Returns: An open file handle.
    /// - Throws: ``SMBError`` if the connection is closed or the file cannot be opened.
    public func openFile(
        _ flags: SMBOpenFlags,
        path: String,
        opLock: SMBOpLock = .none
    ) async throws -> SMBFile {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: .smb2Open)
            guard let bridgeFlags = flags.bridgeValue else {
                throw SMBError.invalidArgument(cause: .openFlagsMustIncludeReadOrWrite, onOperation: .smb2Open)
            }
            let context = try requireContext()

            let bridgeLeaseState: Bridge.LeaseState
            let leaseKey: Data?
            switch opLock {
            case let .lease(state):
                bridgeLeaseState = state.bridgeValue
                leaseKey = Self.generateLeaseKey()
            default:
                bridgeLeaseState = []
                leaseKey = nil
            }

            if opLock != .none {
                try await opLockBreakRouter.install(on: context)
            }

            func open() async throws -> Bridge.FileHandle {
                try await Bridge.open(
                    context: context,
                    path: path,
                    flags: bridgeFlags,
                    opLockLevel: opLock.bridgeValue,
                    leaseState: bridgeLeaseState,
                    leaseKey: leaseKey
                )
            }

            // The file keeps the cache attached now until it closes. Creating or truncating it may change it, or
            // its directory's listing, also when the open fails. It is registered before the server opens it, so
            // that a rename or a delete of its path meanwhile reaches it.
            let attachment = cacheAttachment
            let registration = attachment?.openFiles.beginOpen(path: path)
            let handle: Bridge.FileHandle
            do {
                handle = if attachment != nil, !flags.isDisjoint(with: [.create, .truncate]) {
                    try await reportingChange(at: [path], to: attachment, removing: false) {
                        try await open()
                    }
                }
                else {
                    try await open()
                }
            }
            catch {
                if let registration {
                    attachment?.openFiles.unregister(registration)
                }
                throw error
            }

            if let registration {
                attachment?.openFiles.finishOpen(registration)
            }
            let file = await SMBFile(
                connection: self,
                path: path,
                handle: handle,
                flags: flags,
                cacheAttachment: attachment,
                registration: registration,
                opLockBreakState: opLockBreakState(
                    for: opLock,
                    leaseKey: leaseKey,
                    handle: handle,
                    context: context
                )
            )
            // One more round trip while a cache is attached: the cache compares the file with what it holds.
            await file.reportMetadataAfterOpen()
            return file
        }
    }

    /// Creates and registers the break state of a file opened with an oplock or a lease, or returns `nil`.
    ///
    /// A break that arrives before the state is registered names no open file yet, and is acknowledged right away.
    private func opLockBreakState(
        for opLock: SMBOpLock,
        leaseKey: Data?,
        handle: Bridge.FileHandle,
        context: Bridge.Context
    ) async -> SMBOpLockBreakState? {
        let target: SMBOpLockBreakTarget
        switch opLock {
        case .none:
            return nil
        case .lease:
            guard let leaseKey, let key = Bridge.LeaseKey(leaseKey) else { return nil }
            target = .lease(key)
        case .levelII, .exclusive, .batch:
            guard let fileID = try? await Bridge.fileID(context: context, file: handle) else { return nil }
            target = .opLock(fileID)
        }
        let state = SMBOpLockBreakState(target: target, context: context, router: opLockBreakRouter)
        opLockBreakRouter.register(state)
        return state
    }

    /// Generates a random 16-byte lease key.
    private static func generateLeaseKey() -> Data {
        withUnsafeBytes(of: UUID().uuid) { Data($0) }
    }

    /// Opens a directory on the connected share.
    ///
    /// - Parameter path: The directory path, relative to the share root.
    /// - Returns: An open directory handle.
    /// - Throws: ``SMBError`` if the directory cannot be opened.
    public func openDirectory(path: String = "") async throws -> SMBDirectory {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: .smb2Opendir, allowRoot: true)
            let context = try requireContext()
            let handle = try await Bridge.openDir(context: context, path: path)
            return SMBDirectory(connection: self, path: path, handle: handle)
        }
    }

    // MARK: Management

    /// Creates a directory.
    ///
    /// - Parameters:
    ///   - path: The directory path, relative to the share root.
    ///   - makePath: A Boolean value indicating whether to create missing ancestor directories before creating
    /// `path`.
    /// - Throws: ``SMBError`` if the directory cannot be created.
    public func createDirectory(path: String, makePath: Bool = false) async throws {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: .smb2Mkdir)

            if makePath {
                // check if directory is in the root of the share
                guard path.pathComponents.count > 1 else {
                    try await createDirectory(path: path, makePath: false)
                    return
                }

                // create previous directory if it doesn't exist
                let previous = path.removingLastPathComponent

                switch try await itemExists(path: previous) {
                case .false:
                    try await createDirectory(path: previous, makePath: true)
                case .directory:
                    break
                case .file, .link, .other:
                    throw SMBError.posix(
                        code: POSIXErrorCode.EEXIST.rawValue,
                        operation: "SMBClient.makeDirectory",
                        message: "Path component already exists and is not a directory"
                    )
                }
            }

            let context = try requireContext()
            try await reportingChange(at: [path], to: cacheAttachment, removing: false) {
                try await Bridge.makeDir(context: context, path: path)
            }
        }
    }

    /// Removes an empty directory.
    ///
    /// - Parameter path: The directory path, relative to the share root.
    /// - Throws: ``SMBError`` if the directory cannot be removed.
    public func deleteDirectory(path: String) async throws {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: .smb2Rmdir)
            let context = try requireContext()
            try await reportingChange(at: [path], to: cacheAttachment, removing: true) {
                try await Bridge.removeDir(context: context, path: path)
            }
        }
    }

    /// Removes a file or link.
    ///
    /// - Parameter path: The path to remove, relative to the share root.
    /// - Throws: ``SMBError`` if the path cannot be removed.
    public func deleteFile(path: String) async throws {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: .smb2Unlink)
            let context = try requireContext()
            try await reportingChange(at: [path], to: cacheAttachment, removing: true) {
                try await Bridge.unlink(context: context, path: path)
            }
        }
    }

    /// Moves or renames a share entry.
    ///
    /// - Parameters:
    ///   - oldPath: The current path, relative to the share root.
    ///   - newPath: The destination path, relative to the share root.
    /// - Throws: ``SMBError`` if the rename fails.
    public func rename(from oldPath: String, to newPath: String) async throws {
        try await self.withOperation {
            let oldPath = try self.validatePath(oldPath, operation: .smb2Rename)
            let newPath = try self.validatePath(newPath, operation: .smb2Rename)
            let context = try requireContext()
            try await reportingRename(from: oldPath, to: newPath, attachment: cacheAttachment) {
                try await Bridge.rename(context: context, oldPath: oldPath, newPath: newPath)
            }
        }
    }

    /// Truncates a file by path.
    ///
    /// - Parameters:
    ///   - path: The file path, relative to the share root.
    ///   - newSize: The size the file is given, in bytes.
    /// - Throws: ``SMBError`` if the file cannot be truncated.
    public func truncateFile(path: String, toSize newSize: FileSize) async throws {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: .smb2Truncate)
            let context = try requireContext()
            try await reportingChange(at: [path], to: cacheAttachment, removing: false) {
                try await Bridge.truncate(context: context, path: path, length: newSize)
            }
        }
    }

    /// Reads the destination of a symbolic link.
    ///
    /// - Parameters:
    ///   - path: The link path, relative to the share root.
    ///   - bufferSize: The maximum number of bytes to read for the target.
    /// - Returns: The link target path.
    /// - Throws: ``SMBError`` if the link cannot be read.
    public func followLink(path: String, bufferSize: FileSize = 16384) async throws -> String {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: .smb2Readlink)
            let context = try requireContext()
            return try await Bridge.readLink(context: context, path: path, bufferSize: Int(clamping: bufferSize))
        }
    }

    /// Creates a symbolic link at the given path.
    ///
    /// Windows symbolic links are typed, so a link to a directory has to be created as one. Unless `isDirectory`
    /// says otherwise, the target is looked up and the link is created as a directory link when the target is a
    /// directory. A target that starts with a drive letter (`C:\data`) or a path separator is taken as absolute on
    /// the server, and anything else as relative to the directory the link lives in. Windows servers normally allow
    /// creating symbolic links only for administrators.
    ///
    /// - Parameters:
    ///   - path: The link path, relative to the share root.
    ///   - destination: The target path that the link will point to.
    ///   - isDirectory: `true` to create a directory link and `false` to create a file link. Pass `nil`, the
    /// default, to look the target up first: a relative target is resolved against the directory that holds the
    /// link and an absolute one against the share root. A target that cannot be found or inspected, such as a
    /// drive-letter path, is treated as a file. Servers that cannot store directory links, such as Samba, reject a
    /// directory link, in which case a looked-up directory target falls back to a file link, which they accept. An
    /// explicit `true` is never retried.
    ///   - isAbsolute: Pass `true` to treat the target as an absolute path on the server even if it does not start
    /// with a drive letter or separator. Defaults to `false`.
    /// - Throws: ``SMBError`` if the link cannot be created.
    public func createSymLink(
        path: String,
        destination: String,
        isDirectory: Bool? = nil,
        isAbsolute: Bool = false
    ) async throws {
        let path = try self.validatePath(path, operation: .smb2MakeLink)
        guard !destination.isEmpty else {
            throw SMBError.invalidArgument(cause: .pathMustNotBeEmpty, onOperation: .smb2MakeLink)
        }

        guard let isDirectory else {
            let targetIsDirectory = try await self.withOperation {
                try await linkTargetIsDirectory(target: destination, linkPath: path, isAbsolute: isAbsolute)
            }
            do {
                try await createSymLink(
                    path: path,
                    destination: destination,
                    isDirectory: targetIsDirectory,
                    isAbsolute: isAbsolute
                )
            }
            catch let directoryLinkError as SMBError where targetIsDirectory {
                do {
                    try await createSymLink(
                        path: path,
                        destination: destination,
                        isDirectory: false,
                        isAbsolute: isAbsolute
                    )
                }
                catch {
                    throw directoryLinkError
                }
            }
            return
        }

        try await self.withOperation {
            let context = try requireContext()
            try await reportingChange(at: [path], to: cacheAttachment, removing: false) {
                try await Bridge.makeLink(
                    context: context,
                    path: path,
                    destination: destination,
                    isDirectory: isDirectory,
                    isAbsolute: isAbsolute
                )
            }
        }
    }

    /// Creates a hard link to an existing file.
    ///
    /// Both paths must be relative to the same share. The source file must exist, and the destination path must not
    /// already exist.
    ///
    /// - Parameters:
    ///   - path: The new hard-link path, relative to the share root.
    ///   - existingPath: The existing file path that the new link will point to.
    /// - Throws: ``SMBError`` if the hard link cannot be created.
    public func createHardLink(path: String, existingPath: String) async throws {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: .smb2Link)
            let existingPath = try self.validatePath(existingPath, operation: .smb2Link)
            let context = try requireContext()
            // The existing file's link count and change time change too.
            try await reportingChange(at: [path, existingPath], to: cacheAttachment, removing: false) {
                try await Bridge.makeHardLink(context: context, existingPath: existingPath, newPath: path)
            }
        }
    }

    /// Returns metadata for a path.
    ///
    /// While a cache is attached with ``attachCache(_:)``, the cache may answer instead of the server.
    ///
    /// - Parameter path: The path to inspect, relative to the share root.
    /// - Returns: File metadata.
    /// - Throws: ``SMBError`` if metadata cannot be read.
    public func stat(path: String) async throws -> SMBStat {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: .smb2Stat, allowRoot: true)
            let context = try requireContext()
            guard let cache else {
                return try await SMBStat(Bridge.fileStatistics(context: context, path: path))
            }

            return try await withCacheRequest(on: cache) { request in
                switch await cache.retrieveStat(path: path, request: request) {
                case let .exists(stat):
                    return stat
                case .doesNotExist:
                    throw SMBError.cachedPathNotFound(path)
                case nil:
                    break
                }

                let stat: SMBStat
                do {
                    stat = try await SMBStat(Bridge.fileStatistics(context: context, path: path))
                }
                catch let error as SMBError where error.isPathNotFound {
                    await cache.storeStat(nil, path: path, request: request)
                    throw error
                }
                await cache.storeStat(stat, path: path, request: request)
                return stat
            }
        }
    }

    /// Returns whether an item exists at a path, and what kind of item it is.
    ///
    /// This method returns ``SMBItemExistence/false`` when the server reports that `path` does not exist. When an
    /// item exists, the result describes the node kind reported by the server.
    ///
    /// A leading `/` in `path` is ignored, so `"/folder"` is treated as `"folder"` relative to the connected share
    /// root.
    ///
    /// - Parameter path: The item path to inspect, relative to the share root.
    /// - Returns: The existence and kind of the item at `path`.
    /// - Throws: ``SMBError`` if the connection is closed, metadata cannot be read, or `path` is invalid.
    public func itemExists(path: String) async throws -> SMBItemExistence {
        try await self.withOperation {
            do {
                let stat = try await stat(path: path)
                return SMBItemExistence(stat.type)
            }
            catch let error as SMBError {
                if error.isPathNotFound {
                    return .false
                }
                else {
                    throw error
                }
            }
        }
    }

    /// Changes the timestamps of a file or directory.
    ///
    /// Only the timestamps that are provided are updated; omitted timestamps are left unchanged on the server.
    ///
    /// - Parameters:
    ///   - path: The path to the file or directory, relative to the share root.
    ///   - creation: The new creation time, or `nil` to leave it unchanged.
    ///   - change: The new metadata-change time, or `nil` to leave it unchanged.
    ///   - write: The new last-write time, or `nil` to leave it unchanged.
    ///   - access: The new last-access time, or `nil` to leave it unchanged.
    /// - Throws: ``SMBError`` if the connection is closed, the path is invalid, or the server rejects the update.
    public func changeDate(
        path: String,
        creation: Date? = nil,
        change: Date? = nil,
        write: Date? = nil,
        access: Date? = nil
    ) async throws {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: .smb2SetBasicInfo)
            let context = try requireContext()
            try await reportingChange(at: [path], to: cacheAttachment, removing: false) {
                try await Bridge.setStats(
                    context: context,
                    path: path,
                    creationTime: creation,
                    lastAccessTime: access,
                    lastWriteTime: write,
                    changeTime: change
                )
            }
        }
    }

    /// Returns the file attributes for a path.
    ///
    /// - Parameter path: The path to the file or directory, relative to the share root.
    /// - Returns: The current file attributes.
    /// - Throws: ``SMBError`` if the connection is closed, the path is invalid, or the server rejects the query.
    public func attributes(path: String) async throws -> SMBFileAttributes {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: .smb2SetBasicInfo, allowRoot: true)
            let context = try requireContext()
            return try await SMBFileAttributes(rawValue: Bridge.fileAttributes(context: context, path: path).rawValue)
        }
    }

    /// Changes the attributes of a file or directory.
    ///
    /// The closure receives the current attributes and returns the new ones, making it easy to mutate individual
    /// flags while leaving others intact.
    ///
    /// - Parameters:
    ///   - path: The path to the file or directory, relative to the share root.
    ///   - change: A closure that receives the current attributes and returns the updated attributes.
    /// - Throws: ``SMBError`` if the connection is closed, the path is invalid, or the server rejects the update.
    public func changeAttributes(
        path: String,
        _ change: (SMBFileAttributes) -> SMBFileAttributes
    ) async throws {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: .smb2SetBasicInfo)
            let context = try requireContext()
            let current = try await attributes(path: path)
            let new = change(current)
            // On the wire, FileAttributes 0 means "leave unchanged" (MS-FSCC); clearing every flag must be sent as
            // FILE_ATTRIBUTE_NORMAL instead.
            try await reportingChange(at: [path], to: cacheAttachment, removing: false) {
                try await Bridge.setStats(
                    context: context,
                    path: path,
                    fileAttributes: Bridge
                        .FileAttributes(rawValue: new.isEmpty ? SMBFileAttributes.normal.rawValue : new.rawValue)
                )
            }
        }
    }

    /// Returns filesystem statistics for a path.
    ///
    /// - Parameter path: A path on the share.
    /// - Returns: Filesystem statistics reported by the server.
    /// - Throws: ``SMBError`` if statistics cannot be read.
    public func filesystemStat(path: String = "") async throws -> SMBFilesystemStat {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: .smb2Statvfs, allowRoot: true)
            let context = try requireContext()
            return try await SMBFilesystemStat(Bridge.statVFS(context: context, path: path))
        }
    }

    /// Returns the live bridge context or throws if the connection is closed.
    func requireContext() throws -> Bridge.Context {
        let context = try protectedContext.require {
            .operationRequestedAfterConnectionClosed
        }
        guard context.isAlive else {
            throw SMBError.operationRequestedAfterConnectionClosed
        }
        return context
    }

    /// Atomically closes watcher registration and takes ownership of the context and registered watchers.
    private func takeContextAndNotifyWatchers() -> (context: Bridge.Context?, watchers: [SMBNotifyWatcherState]) {
        // Admission closes first: `startKeepAlive(_:)` checks it under the keep-alive's lock, so a keep-alive
        // started concurrently is either refused or installed before `stopKeepAlive()` and stopped by it. The
        // command timeout it imposed stays, so the shutdown does not wait for TCP to give up on a server that
        // stopped answering, and nothing is enqueued for a context about to be destroyed.
        closeOperationAdmission()
        stopKeepAlive(restoringTimeout: false)
        return protectedNotifyWatchers.withLock { watchers in
            let context = protectedContext.take()
            let activeWatchers = Array(watchers.values)
            watchers.removeAll()
            return (context, activeWatchers)
        }
    }

    public var debugDescription: String {
        "SMBClient(server: \(server.debugDescription), share: \(share), closed: \(closed))"
    }
}

extension SMBError {
    /// A Boolean value indicating whether the error represents a missing path.
    var isPathNotFound: Bool {
        switch self {
        case let .ntStatus(status, _, _, _):
            status == .noSuchFile || status == .objectNameNotFound || status == .objectPathNotFound
        case let .posix(code, _, _):
            code == POSIXErrorCode.ENOENT.rawValue
        default:
            false
        }
    }
}
