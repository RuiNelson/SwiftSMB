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
/// connection. Use separate connections to run operations in parallel. Metadata queries (``stat(path:)`` and
/// ``SMBFile/stat``) and positional reads and writes (``SMBFile/pread(upTo:at:blockSize:)`` and
/// ``SMBFile/pwrite(_:at:blockSize:)``) are the exception: concurrent ones share the connection instead of waiting for
/// each other, as do the blocks of a transfer.
///
/// Using the client after ``close()`` is an ``SMBMisuseError``: a debug build stops there with an assertion failure,
/// and a release build throws it.
public final class SMBClient: SMBClientProtocol, SMBClientWithCache {
    /// Tells this client apart from any other.
    public let id = Foundation.UUID()

    /// The server this connection is attached to.
    public let server: SMBLocation

    /// The connected share name.
    public let share: String

    /// The configuration used to create the connection.
    public let configuration: SMBConfiguration

    /// The snapshot of the share that the client reads, or `nil` if it reads and changes the share as it is. See
    /// ``fork(at:)``.
    public let snapshot: SMBSnapshot?

    /// The negotiated SMB dialect.
    public let negotiatedDialect: SMBConfiguration.Dialect

    /// The GUID that uniquely identifies the connected SMB server.
    ///
    /// SMB wire byte order is normalized before the UUID is constructed.
    public let serverGUID: UUID

    /// The SMB session identifier.
    public let sessionID: UInt64

    /// The maximum read size advertised by the connected server.
    public let maxReadSize: FileSize

    /// The maximum write size advertised by the connected server.
    public let maxWriteSize: FileSize

    /// The credentials used to connect, kept so ``fork()`` can authenticate another connection.
    private let credentials: SMBCredentials?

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

    /// The default read block size accepted by the server.
    ///
    /// This value is the configured ``SMBConfiguration/blockSize``, or the library default (2 MiB), clamped to
    /// ``maxReadSize``.
    public var acceptedReadBlockSize: FileSize {
        clampedReadBlockSize(nil)
    }

    /// The default write block size accepted by the server.
    ///
    /// This value is the configured ``SMBConfiguration/blockSize``, or the library default (2 MiB), clamped to
    /// ``maxWriteSize``.
    public var acceptedWriteBlockSize: FileSize {
        clampedWriteBlockSize(nil)
    }

    // MARK: Lifecycle

    /// Creates a connection around an already connected bridge context and its negotiated session values.
    init(
        server: SMBLocation,
        share: String,
        configuration: SMBConfiguration,
        snapshot: SMBSnapshot? = nil,
        credentials: SMBCredentials?,
        context: Bridge.Context,
        negotiatedDialect: SMBConfiguration.Dialect,
        serverGUID: UUID,
        sessionID: UInt64,
        maxReadSize: FileSize,
        maxWriteSize: FileSize
    ) {
        self.server = server
        self.share = share
        self.configuration = configuration
        self.snapshot = snapshot
        self.credentials = credentials
        self.negotiatedDialect = negotiatedDialect
        self.serverGUID = serverGUID
        self.sessionID = sessionID
        self.maxReadSize = maxReadSize
        self.maxWriteSize = maxWriteSize
        protectedCommandTimeout = Protected(
            SMBCommandTimeout(seconds: SMBConfiguration.libsmb2TimeoutSeconds(for: configuration.timeout)),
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
    /// holds of its own stays connected. Calling this method more than once is allowed. After disconnection, using
    /// this connection or handles created from it is an ``SMBMisuseError/clientUsedAfterClosing``.
    ///
    /// - Throws: ``SMBError`` if the server reports a disconnection error.
    public func close() async throws {
        let resources = takeContextAndNotifyWatchers()
        opLockBreakRouter.shutDown()
        // After the context is gone, so that `attachCache(_:)` cannot attach a cache again.
        detachCache()
        guard let context = resources.context else { return }
        // Withdraws a request that waits on the server, such as a blocking lock: the watchers need the queue to stop.
        context.markClosing()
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
    /// Once graceful disconnection begins, new operations fail with ``SMBMisuseError/clientUsedAfterClosing``. Nested
    /// work and cleanup belonging to an admitted operation can continue until that operation finishes. An explicit
    /// ``close()`` takes precedence and can interrupt the operations being drained. An attached cache stays attached
    /// while they drain, and is detached when the share is disconnected.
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
    /// - ``SMBConfiguration/blockSize`` is the larger of ``acceptedReadBlockSize`` and ``acceptedWriteBlockSize``.
    /// Each direction is still clamped to the server maximum, so the new connection reads and writes in the same blocks
    /// as this one.
    /// - ``SMBConfiguration/timeout`` is the command timeout you chose: the configured one, or the one set with
    /// ``timeout``. A timeout the keep-alive imposed is not inherited (see ``startKeepAlive(_:)``), since it is also
    /// the new connection's connection timeout; the new connection has no keep-alive.
    ///
    /// The dialect and the other negotiation options are negotiated again from the configured preferences.
    ///
    /// A cache attached with ``attachCache(_:)`` when this method is called is attached to the new connection too,
    /// which shares it with this one: renames and deletes through either connection reach the files the other has
    /// open with that cache. To run operations without the cache, detach it from the new connection.
    ///
    /// The fork of a connection that reads a snapshot reads the same ``snapshot``.
    ///
    /// Cancelling the task interrupts the new connection, and leaves this one as it is.
    ///
    /// - Returns: A new connection to ``share``.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` if this connection is closed, `CancellationError` when the
    /// task is cancelled, or ``SMBError`` if the new connection cannot be established.
    public func fork() async throws -> SMBClient {
        try await self.withOperation {
            let cacheAttachment = cacheAttachment
            let forked = try await connectAgain(snapshot: snapshot)
            // The same attachment, not a new one, so both connections share its registry of open files.
            forked.protectedCacheAttachment.current = cacheAttachment
            return forked
        }
    }

    /// Makes a connection like this one, without its cache, to the share as it is or to one of its snapshots.
    func connectAgain(snapshot: SMBSnapshot?) async throws -> SMBClient {
        _ = try requireContext()
        var configuration = configuration

        // `nil` and `.infinity` both disable command timeouts, so an unchanged timeout keeps its configured form. A
        // timeout the keep-alive imposed is left out: it would also bound the new connection's connect (1-2 s), and the
        // fork has no keep-alive.
        let configuredSeconds = SMBConfiguration.libsmb2TimeoutSeconds(for: configuration.timeout)
        let userSeconds = protectedCommandTimeout.current.chosenByUser
        if userSeconds != configuredSeconds {
            configuration.timeout = userSeconds == 0 ? nil : TimeInterval(userSeconds)
        }

        let blockSize = max(acceptedReadBlockSize, acceptedWriteBlockSize)
        if blockSize > 0 {
            configuration.blockSize = blockSize
        }

        return try await SMBClient(
            server,
            share: share,
            credentials: credentials,
            configuration: configuration,
            snapshot: snapshot
        )
    }

    /// The round-trip time of an SMB echo request, in seconds.
    ///
    /// Each access sends a request, so it also tells whether the server still answers. The time that the request waits
    /// for other operations on the connection does not count.
    ///
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` if the connection is closed, or ``SMBError`` if the echo
    /// request fails.
    public var latency: TimeInterval {
        get async throws {
            try await self.withOperation {
                let context = try requireContext()
                let times = Protected(
                    (start: UInt64(0), end: UInt64(0)),
                    label: "com.ruinelson.SwiftSMB.SMBClient.latency"
                )
                try await Bridge.echo(
                    context: context,
                    onStart: { times.withLock { $0.start = DispatchTime.now().uptimeNanoseconds } },
                    onFinish: { _ in times.withLock { $0.end = DispatchTime.now().uptimeNanoseconds } }
                )
                let (start, end) = times.current
                return TimeInterval(end - start) / 1_000_000_000
            }
        }
    }

    /// The command timeout for operations on this connection, in seconds; `.infinity` when there is none.
    ///
    /// Positive finite values are rounded up to whole seconds for `libsmb2` (and clamped to `Int32.max`). Pass
    /// `.infinity` to disable command timeouts. Zero, negative, and NaN values stop the process. Reading or setting
    /// this property after ``close()`` is a misuse: a debug build stops with an assertion failure, and a release build
    /// reads `0` or ignores the new value.
    ///
    /// Setting a value replaces any command timeout that ``startKeepAlive(_:)`` imposed, and the keep-alive no longer
    /// removes it when it stops. Setting `.infinity` while a keep-alive runs removes the protection that timeout gave:
    /// an echo to a server that no longer answers can then hold the connection, and a ``close()`` behind it, until the
    /// operating system gives up on the TCP connection. A later ``startKeepAlive(_:)`` imposes a timeout again.
    ///
    /// The command timeout is also how long a blocking ``SMBFile/lock(_:nonBlocking:range:)`` waits; `.infinity` lets
    /// it wait indefinitely. For transfers, reads and writes of several blocks, and metadata queries, it is how long
    /// the
    /// connection may go without progress, so a large block over a slow link does not exceed it.
    public var timeout: TimeInterval {
        get {
            guard !closed else {
                smbMisuseAssertion(.clientUsedAfterClosing)
                return 0
            }
            let seconds = protectedCommandTimeout.current.seconds
            return seconds == 0 ? .infinity : TimeInterval(seconds)
        }
        set {
            precondition(
                newValue == .infinity || (newValue.isFinite && newValue > 0),
                "timeout must be positive or .infinity"
            )
            guard !closed else {
                smbMisuseAssertion(.clientUsedAfterClosing)
                return
            }
            let seconds = SMBConfiguration.libsmb2TimeoutSeconds(for: newValue)
            protectedCommandTimeout.withLock { $0.setByUser(seconds) }
            applyCommandTimeoutInBackground()
        }
    }

    /// The command timeout in force on the context, in seconds; `0` when there is none. Read without the queue.
    var commandTimeoutSeconds: Int {
        protectedCommandTimeout.current.seconds
    }

    /// Returns the owner, group, and discretionary access-control list of an item.
    ///
    /// The descriptor can be changed and handed to ``setSecurityDescriptor(_:path:)``. Leave out the components you did
    /// not change: setting the owner or the group takes rights that reading them does not.
    ///
    /// - Parameter path: The path to the item, relative to the share root. An empty path is the share root.
    /// - Returns: The security descriptor, without the system access-control list, which takes a privilege to read.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` if the connection is closed, or ``SMBError`` if the item
    /// does not exist or the server does not let the user read its descriptor.
    public func securityDescriptor(path: String) async throws -> SMBSecurityDescriptor {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.securityDescriptor", allowRoot: true)
            let context = try requireContext()
            return try await SMBSecurityDescriptor(Bridge.securityDescriptor(context: context, path: path))
        }
    }

    /// Returns what the user the client is connected as may do with an item.
    ///
    /// The server works it out from the access-control list of the item and the groups of the user, so it is the way to
    /// find out, for example, whether to offer to change a file:
    ///
    /// ```swift
    /// let rights = try await client.accessRights(path: "report.pdf")
    /// let canWrite = rights.contains(.writeData)
    /// ```
    ///
    /// A right is no promise that an operation succeeds: another client can have the file open, or the item can change
    /// in the meantime. Windows servers leave out what the permissions of the share itself take away.
    ///
    /// - Parameter path: The path to the item, relative to the share root. An empty path is the share root.
    /// - Returns: The rights, each on its own instead of as the generic ones. Empty if the server denies the user any
    /// access to the item.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` if the connection is closed, or ``SMBError`` if the item
    /// does not exist or the server cannot tell.
    public func accessRights(path: String) async throws -> SMBSecurityDescriptor.AccessMask {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.accessRights", allowRoot: true)
            let context = try requireContext()
            return try await SMBSecurityDescriptor.AccessMask(
                rawValue: Bridge.maximalAccess(context: context, path: path).rawValue
            )
        }
    }

    /// Sets the owner, group, or discretionary access-control list for an item.
    ///
    /// Only non-`nil` descriptor components are sent. Supplying an empty access-control list sets an empty DACL; it
    /// does not leave the existing DACL unchanged.
    ///
    /// - Parameters:
    ///   - descriptor: The security descriptor components to update.
    ///   - path: The path to the item, relative to the share root.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` if the connection is closed, or ``SMBError`` if the
    /// descriptor is invalid or the server rejects the security update.
    public func setSecurityDescriptor(_ descriptor: SMBSecurityDescriptor, path: String) async throws {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.setSecurityDescriptor")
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
    /// A named stream is always read from the server, and so is a file opened with ``SMBFile/Sharing/delete``, which
    /// can leave `path` while it is open.
    ///
    /// - Parameters:
    ///   - flags: What to open the file for, and whether to create or truncate it.
    ///   - path: The path to the file, relative to the share root.
    ///   - stream: The named stream to open, or `nil` for the contents of the file. Creating a stream of a file that
    /// does not exist creates the file too, and truncating a stream leaves the rest of the file as it is.
    ///   - sharing: What others may do with the file while it is open. By default they may read and write it, but not
    /// rename or delete it.
    ///   - opLock: The opportunistic lock level to request, or ``SMBFile/OpLock/none`` for no oplock.
    /// - Returns: An open file handle.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` if the connection is closed, or ``SMBError`` if the file
    /// cannot be opened, with ``SMBStatus/sharingViolation`` when it is open elsewhere in a way that conflicts.
    public func openFile(
        _ flags: SMBFile.OpenFlags,
        path: String,
        stream: String? = nil,
        sharing: SMBFile.Sharing = [.read, .write],
        opLock: SMBFile.OpLock = .none
    ) async throws -> SMBFile {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.openFile")
            if let stream {
                try SMBPathValidation.validateStreamName(stream, operation: "SMBClient.openFile")
            }
            guard let bridgeFlags = flags.bridgeValue else {
                throw SMBError.invalidArgument(.openFlagsMustIncludeReadOrWrite, operation: "SMBClient.openFile")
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
                    path: stream.map { "\(path):\($0)" } ?? path,
                    flags: bridgeFlags,
                    sharing: sharing.bridgeValue,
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
                stream: stream,
                handle: handle,
                flags: flags,
                sharing: sharing,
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
        for opLock: SMBFile.OpLock,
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
    /// The entries are read from the server in parts, as ``SMBDirectory`` gets to them. A file that is created or
    /// deleted in the directory meanwhile may be among them or not.
    ///
    /// - Parameters:
    ///   - path: The directory path, relative to the share root.
    ///   - pattern: What the names of the entries must match, or `nil` for all of them. See
    /// ``listDirectory(path:matching:)``.
    /// - Returns: An open directory handle.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` if the connection is closed, or ``SMBError`` if the
    /// directory cannot be opened.
    public func openDirectory(path: String = "", matching pattern: String? = nil) async throws -> SMBDirectory {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.openDirectory", allowRoot: true)
            if let pattern {
                try SMBPathValidation.validatePattern(pattern, operation: "SMBClient.openDirectory")
            }
            let context = try requireContext()
            let handle = try await Bridge.openDir(context: context, path: path, pattern: pattern ?? "*")
            return SMBDirectory(connection: self, path: path, handle: handle)
        }
    }

    // MARK: Management

    /// Creates a directory.
    ///
    /// An existing directory at `path` counts as success. An existing file or symbolic link at `path` throws
    /// ``SMBFileTransferErrors/remotePathIsAFile(path:)``. So does, when `makePath` is `true`, an ancestor that is
    /// neither a directory nor a link to one.
    ///
    /// - Parameters:
    ///   - path: The directory path, relative to the share root.
    ///   - makePath: A Boolean value indicating whether to create missing ancestor directories before creating
    /// `path`.
    /// - Throws: ``SMBFileTransferErrors/remotePathIsAFile(path:)``, ``SMBMisuseError/clientUsedAfterClosing``, or
    /// ``SMBError``.
    public func createDirectory(path: String, makePath: Bool = false) async throws {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.createDirectory")
            // Before anything is looked up: what the snapshot holds must not decide how the call ends.
            try requireContext().requireWritable(operation: "SMBClient.createDirectory")

            // The server is asked, never the cache: with a stale answer, a directory others deleted would not be
            // created.
            if let existing = try await statOnServer(path: path) {
                if existing.type == .directory {
                    return
                }
                throw SMBFileTransferErrors.remotePathIsAFile(path: path)
            }

            if makePath, path.pathComponents.count > 1 {
                let previous = path.removingLastPathComponent
                if let parentStat = try await statFollowingLinks(path: previous) {
                    guard parentStat.type == .directory else {
                        throw SMBFileTransferErrors.remotePathIsAFile(path: previous)
                    }
                }
                else {
                    try await createDirectory(path: previous, makePath: true)
                }
            }

            let context = try requireContext()
            do {
                try await reportingChange(at: [path], to: cacheAttachment, removing: false) {
                    try await Bridge.makeDir(context: context, path: path)
                }
            }
            catch let error as SMBError where error.isAlreadyExists {
                // Another client may have created the directory between our stat and mkdir.
                if let existing = try await statOnServer(path: path) {
                    if existing.type == .directory {
                        return
                    }
                    throw SMBFileTransferErrors.remotePathIsAFile(path: path)
                }
                throw error
            }
        }
    }

    /// Removes an empty directory.
    ///
    /// - Parameter path: The directory path, relative to the share root.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` or ``SMBError``.
    public func deleteDirectory(path: String) async throws {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.deleteDirectory")
            let context = try requireContext()
            try await reportingChange(at: [path], to: cacheAttachment, removing: true) {
                try await Bridge.removeDir(context: context, path: path)
            }
        }
    }

    /// Removes a file or link.
    ///
    /// - Parameter path: The path to remove, relative to the share root.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` or ``SMBError``.
    public func deleteFile(path: String) async throws {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.deleteFile")
            let context = try requireContext()
            try await reportingChange(at: [path], to: cacheAttachment, removing: true) {
                try await Bridge.unlink(context: context, path: path)
            }
        }
    }

    /// Moves or renames a share entry.
    ///
    /// By default nothing may exist at `newPath`: otherwise the server refuses with
    /// ``SMBStatus/objectNameCollision``.
    ///
    /// With `overwrite` set to `true`, the server replaces a file at `newPath` in one step, so other clients find
    /// either the old file or the new one there, and never a partial one. Samba can still, rarely, answer a client that
    /// opens the file at that very moment with ``SMBStatus/objectNameNotFound``; trying again finds the new file. The
    /// replaced file is gone, with its attributes and security descriptor. The server refuses, and both items stay as
    /// they were, when `newPath` is a directory, or a file that is open, in this client or in any other: Windows and
    /// Samba answer ``SMBStatus/accessDenied``. This method then throws, and tries nothing else: any other way to
    /// replace the file would leave nothing at `newPath` for a moment.
    ///
    /// - Parameters:
    ///   - oldPath: The current path, relative to the share root.
    ///   - newPath: The destination path, relative to the share root.
    ///   - overwrite: Whether to replace an existing file at `newPath`.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` or ``SMBError``.
    public func rename(from oldPath: String, to newPath: String, overwrite: Bool = false) async throws {
        try await self.withOperation {
            let oldPath = try self.validatePath(oldPath, operation: "SMBClient.rename")
            let newPath = try self.validatePath(newPath, operation: "SMBClient.rename")
            let context = try requireContext()
            try await reportingRename(from: oldPath, to: newPath, attachment: cacheAttachment) {
                try await Bridge.rename(
                    context: context,
                    oldPath: oldPath,
                    newPath: newPath,
                    replacesExisting: overwrite
                )
            }
        }
    }

    /// Truncates a file by path.
    ///
    /// - Parameters:
    ///   - path: The file path, relative to the share root.
    ///   - newSize: The size the file is given, in bytes.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` or ``SMBError``.
    public func truncateFile(path: String, toSize newSize: FileSize) async throws {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.truncateFile")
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
    ///   - bufferSize: The maximum number of bytes to read for the target. Must be greater than zero.
    /// - Returns: The link target path.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` or ``SMBError``.
    public func followLink(path: String, bufferSize: FileSize = 16384) async throws -> String {
        precondition(bufferSize > 0, "bufferSize must be greater than zero")
        return try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.followLink")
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
    /// link and an absolute one against the share root. A `..` leads out of the directory that a link before it leads
    /// to, also when that link is on `path`; servers that follow links themselves tell where that is only over SMB
    /// 3.1.1. A target that cannot be found or inspected, such as a drive-letter path, is treated as a file. Servers
    /// that cannot store directory links, such as Samba, reject a directory link, in which case a looked-up directory
    /// target falls back to a file link, which they accept. An explicit `true` is never retried.
    ///   - isAbsolute: Pass `true` to treat the target as an absolute path on the server even if it does not start
    /// with a drive letter or separator. Defaults to `false`.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` or ``SMBError``.
    public func createSymLink(
        path: String,
        destination: String,
        isDirectory: Bool? = nil,
        isAbsolute: Bool = false
    ) async throws {
        let path = try self.validatePath(path, operation: "SMBClient.createSymLink")
        guard !destination.isEmpty else {
            throw SMBError.invalidArgument(.pathMustNotBeEmpty, operation: "SMBClient.createSymLink")
        }

        guard let isDirectory else {
            let targetIsDirectory = try await self.withOperation {
                try requireContext().requireWritable(operation: "SMBClient.createSymLink")
                return try await linkTargetIsDirectory(target: destination, linkPath: path, isAbsolute: isAbsolute)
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
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` or ``SMBError``.
    public func createHardLink(path: String, existingPath: String) async throws {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.createHardLink")
            let existingPath = try self.validatePath(existingPath, operation: "SMBClient.createHardLink")
            let context = try requireContext()
            // The existing file's link count and change time change too.
            try await reportingChange(at: [path, existingPath], to: cacheAttachment, removing: false) {
                try await Bridge.makeHardLink(context: context, existingPath: existingPath, newPath: path)
            }
        }
    }

    /// Returns metadata for a path, or `nil` when nothing exists at `path`.
    ///
    /// The metadata of a symbolic link is that of the item it leads to when the server follows links, as Samba does by
    /// default, and its own when the server leaves them to the client, as Windows does.
    ///
    /// While a cache is attached with ``attachCache(_:)``, the cache may answer instead of the server.
    ///
    /// - Parameter path: The path to inspect, relative to the share root.
    /// - Returns: File metadata, or `nil` if nothing exists at `path`.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` or ``SMBError`` for errors other than a missing path.
    public func stat(path: String) async throws -> SMBStat? {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.stat", allowRoot: true)
            let context = try requireContext()
            guard let cache else {
                return try await Self.requestStat(context: context, path: path)
            }

            return try await withCacheRequest(on: cache) { request in
                switch await cache.retrieveStat(path: path, request: request) {
                case let .exists(stat):
                    return stat
                case .doesNotExist:
                    return nil
                case nil:
                    break
                }

                let stat = try await Self.requestStat(context: context, path: path)
                await cache.storeStat(stat, path: path, request: request)
                return stat
            }
        }
    }

    /// Like ``stat(path:)`` for a validated path, but always asks the server, for decisions that a stale answer would
    /// get wrong. An attached cache is handed the answer.
    func statOnServer(path: String) async throws -> SMBStat? {
        let context = try requireContext()
        guard let cache else {
            return try await Self.requestStat(context: context, path: path)
        }

        return try await withCacheRequest(on: cache) { request in
            await cache.beginRequest(request)
            let stat = try await Self.requestStat(context: context, path: path)
            await cache.storeStat(stat, path: path, request: request)
            return stat
        }
    }

    /// Asks the server for the metadata of the item at a path, or `nil` if there is none.
    private static func requestStat(context: Bridge.Context, path: String) async throws -> SMBStat? {
        do {
            return try await SMBStat(Bridge.fileStatisticsLeavingLinks(context: context, path: path))
        }
        catch let error as SMBError where error.isNotFound {
            return nil
        }
    }

    /// Returns metadata for a regular file, or `nil` if the path does not exist or is not a regular file.
    ///
    /// - Parameter path: The path to inspect, relative to the share root.
    /// - Returns: Metadata of the regular file, or `nil`.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` or ``SMBError`` for errors other than a missing path.
    public func statFile(path: String) async throws -> SMBStat? {
        guard let stat = try await stat(path: path), stat.type == .file else {
            return nil
        }
        return stat
    }

    /// Returns metadata for a directory, or `nil` if the path does not exist or is not a directory.
    ///
    /// - Parameter path: The path to inspect, relative to the share root.
    /// - Returns: Metadata of the directory, or `nil`.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` or ``SMBError`` for errors other than a missing path.
    public func statDirectory(path: String) async throws -> SMBStat? {
        guard let stat = try await stat(path: path), stat.type == .directory else {
            return nil
        }
        return stat
    }

    /// Returns the named streams of a file or directory.
    ///
    /// The contents of a file are a stream too, one without a name, which this leaves out. Not every file system has
    /// streams: ``SMBFilesystemStat/Flags/namedStreams`` tells.
    ///
    /// - Parameter path: The path to the item, relative to the share root. An empty path is the share root.
    /// - Returns: The streams, none if the item has no more than its contents.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` if the connection is closed, or ``SMBError`` if the item
    /// does not exist.
    public func streams(path: String) async throws -> [SMBFile.NamedStream] {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.streams", allowRoot: true)
            let context = try requireContext()
            return try await Bridge.namedStreams(context: context, path: path).map {
                SMBFile.NamedStream(name: $0.name, size: $0.size)
            }
        }
    }

    /// Returns the path of an item the way the server stores it.
    ///
    /// Servers usually find an item whatever the case of the path it is asked for with. Its canonical path has the case
    /// that a listing shows, which makes it the one to show to people, or to compare with other paths:
    ///
    /// ```swift
    /// try await client.canonicalPath(path: "ANNA/INBOX") // "Anna/Inbox"
    /// ```
    ///
    /// Windows servers can tell since Windows 10 and Windows Server version 1803, and only over SMB 3.1.1.
    ///
    /// - Parameter path: The path to the item, relative to the share root. An empty path is the share root.
    /// - Returns: The path, relative to the share root.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` if the connection is closed, or ``SMBError`` if the item
    /// does not exist or, with ``SMBStatus/notSupported``, if the server cannot tell.
    public func canonicalPath(path: String) async throws -> String {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.canonicalPath", allowRoot: true)
            let context = try requireContext()
            return try await Bridge.normalizedPath(context: context, path: path)
        }
    }

    /// Changes the timestamps of a file or directory.
    ///
    /// Only the timestamps that are provided are updated; omitted timestamps are left unchanged on the server.
    ///
    /// - Parameters:
    ///   - path: The path to the file or directory, relative to the share root.
    ///   - creation: The new creation time, or `nil` to leave it unchanged.
    ///   - modification: The new last-write (modification) time, or `nil` to leave it unchanged.
    ///   - change: The new metadata-change time, or `nil` to leave it unchanged.
    ///   - access: The new last-access time, or `nil` to leave it unchanged.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` or ``SMBError``.
    public func changeDate(
        path: String,
        creation: Date? = nil,
        modification: Date? = nil,
        change: Date? = nil,
        access: Date? = nil
    ) async throws {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.changeDate")
            let context = try requireContext()
            try await reportingChange(at: [path], to: cacheAttachment, removing: false) {
                try await Bridge.setStats(
                    context: context,
                    path: path,
                    creationTime: creation,
                    lastAccessTime: access,
                    lastWriteTime: modification,
                    changeTime: change
                )
            }
        }
    }

    /// Returns the file attributes for a path.
    ///
    /// - Parameter path: The path to the file or directory, relative to the share root.
    /// - Returns: The current file attributes.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` or ``SMBError``.
    public func attributes(path: String) async throws -> SMBStat.Attributes {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.attributes", allowRoot: true)
            let context = try requireContext()
            return try await SMBStat.Attributes(rawValue: Bridge.fileAttributes(context: context, path: path).rawValue)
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
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` or ``SMBError``.
    public func changeAttributes(
        path: String,
        _ change: (SMBStat.Attributes) -> SMBStat.Attributes
    ) async throws {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.changeAttributes")
            let context = try requireContext()
            try context.requireWritable(operation: "SMBClient.changeAttributes")
            let current = try await attributes(path: path)
            let new = change(current)
            // On the wire, FileAttributes 0 means "leave unchanged" (MS-FSCC); clearing every flag must be sent as
            // FILE_ATTRIBUTE_NORMAL instead.
            try await reportingChange(at: [path], to: cacheAttachment, removing: false) {
                try await Bridge.setStats(
                    context: context,
                    path: path,
                    fileAttributes: Bridge
                        .FileAttributes(rawValue: new.isEmpty ? SMBStat.Attributes.normal.rawValue : new.rawValue)
                )
            }
        }
    }

    /// Returns the capacity of the filesystem that holds a path, its volume, and what it supports.
    ///
    /// The values the server does not report are `nil`, empty, or `0`; see each property of ``SMBFilesystemStat``.
    ///
    /// - Parameter path: A path on the share. An empty path is the share root.
    /// - Returns: Filesystem statistics reported by the server.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` or ``SMBError``.
    public func filesystemStat(path: String = "") async throws -> SMBFilesystemStat {
        try await self.withOperation {
            let path = try self.validatePath(path, operation: "SMBClient.filesystemStat", allowRoot: true)
            let context = try requireContext()
            return try await SMBFilesystemStat(Bridge.statVFS(context: context, path: path))
        }
    }

    /// Returns the live bridge context or reports misuse if the connection is closed.
    func requireContext() throws -> Bridge.Context {
        let context = try protectedContext.require(orMisuse: .clientUsedAfterClosing)
        guard context.isAlive else {
            try smbMisuse(.clientUsedAfterClosing)
        }
        return context
    }

    /// Returns the live bridge context without reporting misuse, for background cleanup and deinit.
    func currentLiveContext() -> Bridge.Context? {
        guard let context = protectedContext.current, context.isAlive else {
            return nil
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
}
