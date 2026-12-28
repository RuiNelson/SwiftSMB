import Foundation

/// A client connected to an SMB share.
///
/// ``SMBClient`` is the implementation that talks to a server. Write code against this protocol to run it with another
/// one, such as a test double. The members that return a type only SwiftSMB can create, such as
/// ``SMBClient/openDirectory(path:matching:)`` and ``SMBClient/watchDirectory(path:recursive:filter:)``, belong to
/// ``SMBClient`` alone.
///
/// Paths are relative to the share root, with `/` between their components.
///
/// Using the client after ``close()`` is an ``SMBMisuseError``: a debug build stops there with an assertion failure,
/// and a release build throws it. Values no correct program passes, such as a non-positive timeout or block size, stop
/// the process with a precondition failure in every build.
public protocol SMBClientProtocol: Identifiable, Sendable, AnyObject {
    /// The type of the files the client opens.
    associatedtype File: SMBFileProtocol

    // MARK: Initialization

    /// Connects to a share. A client that exists is connected.
    ///
    /// - Parameters:
    ///   - server: The server hosting the share.
    ///   - share: The share name to connect to.
    ///   - credentials: The credentials for the connection, or `nil` for guest access.
    ///   - configuration: SMB negotiation and transfer options.
    init(
        _ server: SMBLocation,
        share: String,
        credentials: SMBCredentials?,
        configuration: SMBConfiguration
    ) async throws

    /// Lists the disk shares of a server.
    ///
    /// - Parameters:
    ///   - server: The server to query.
    ///   - credentials: The credentials for the query, or `nil` for guest access.
    ///   - configuration: SMB negotiation and connection options.
    ///   - includeHidden: Whether to include shares marked as hidden.
    ///   - detail: How much information to request about each share.
    static func listShares(
        _ server: SMBLocation,
        credentials: SMBCredentials?,
        configuration: SMBConfiguration,
        includeHidden: Bool,
        detail: SMBShare.Detail
    ) async throws -> [SMBShare]

    // MARK: Connection

    /// Closes the client at once, interrupting the operations in progress. Calling it more than once is allowed.
    func close() async throws

    /// Closes the client after the operations already requested have finished.
    func closeGracefully() async throws

    /// Whether the client is closed.
    var closed: Bool { get }

    /// Opens another connection to the same share, with the same credentials and configuration.
    func fork() async throws -> Self

    /// Opens another connection to the same share, to read it as it was when a snapshot was taken.
    ///
    /// - Parameter snapshot: One of the snapshots that ``snapshots()`` returned.
    func fork(at snapshot: SMBSnapshot) async throws -> Self

    // MARK: Session

    /// The server the client is connected to.
    var server: SMBLocation { get }

    /// The connected share name.
    var share: String { get }

    /// The configuration used to connect.
    var configuration: SMBConfiguration { get }

    /// The snapshot of the share that the client reads, or `nil` if it reads and changes the share as it is.
    var snapshot: SMBSnapshot? { get }

    /// The negotiated SMB dialect.
    var negotiatedDialect: SMBConfiguration.Dialect { get }

    /// The GUID that uniquely identifies the connected SMB server.
    var serverGUID: UUID { get }

    /// The SMB session identifier.
    var sessionID: UInt64 { get }

    /// The maximum read size advertised by the connected server.
    var maxReadSize: FileSize { get }

    /// The maximum write size advertised by the connected server.
    var maxWriteSize: FileSize { get }

    /// The block size used for reads by default, clamped to what the server accepts.
    var acceptedReadBlockSize: FileSize { get }

    /// The block size used for writes by default, clamped to what the server accepts.
    var acceptedWriteBlockSize: FileSize { get }

    /// The round-trip time of a request to the server, in seconds.
    var latency: TimeInterval { get async throws }

    /// The command timeout for operations on this connection, in seconds; `.infinity` when there is none.
    ///
    /// Set a positive finite value (rounded up to whole seconds for `libsmb2`), or `.infinity` to disable command
    /// timeouts. Zero, negative, and NaN values stop the process. Reading or setting it after ``close()`` is a misuse:
    /// a debug build stops with an assertion failure, and a release build reads `0` or ignores the new value.
    var timeout: TimeInterval { get set }

    /// Whether a keep-alive is running.
    var isKeepAliveRunning: Bool { get }

    /// Starts sending echo requests while the client is idle, replacing a keep-alive already running.
    func startKeepAlive(_ configuration: SMBKeepAlive.Configuration) throws

    /// Stops the keep-alive, if one is running.
    func stopKeepAlive()

    // MARK: Inspection

    /// Lists the entries of a directory, excluding `.` and `..`.
    ///
    /// - Parameters:
    ///   - path: The directory path. An empty path is the share root.
    ///   - recursive: Whether to include descendants of subdirectories, depth-first.
    ///   - followLinks: Whether a recursive listing also enters the directories that symbolic links lead to.
    func listDirectory(path: String, recursive: Bool, followLinks: Bool) async throws -> [SMBDirectory.Entry]

    /// Lists the entries of a directory whose names match a pattern, excluding `.` and `..`.
    ///
    /// - Parameters:
    ///   - path: The directory path. An empty path is the share root.
    ///   - pattern: What the names must match, with `*` for any characters and `?` for exactly one.
    func listDirectory(path: String, matching pattern: String) async throws -> [SMBDirectory.Entry]

    /// Returns the metadata of a file, directory, or link, or `nil` if nothing exists at `path`.
    func stat(path: String) async throws -> SMBStat?

    /// Returns the metadata of a regular file, or `nil` if `path` does not exist or is not a regular file.
    func statFile(path: String) async throws -> SMBStat?

    /// Returns the metadata of a directory, or `nil` if `path` does not exist or is not a directory.
    func statDirectory(path: String) async throws -> SMBStat?

    /// Returns the Windows attributes of a file or directory.
    func attributes(path: String) async throws -> SMBStat.Attributes

    /// Returns the named streams of a file or directory, without the contents of the file.
    func streams(path: String) async throws -> [SMBFile.NamedStream]

    /// Returns the path of an item the way the server stores it, such as `Anna/Inbox` for `ANNA/INBOX`.
    func canonicalPath(path: String) async throws -> String

    /// Returns the owner, group, and access-control list of an item.
    func securityDescriptor(path: String) async throws -> SMBSecurityDescriptor

    /// Returns what the user the client is connected as may do with an item. Empty if the server denies any access.
    func accessRights(path: String) async throws -> SMBSecurityDescriptor.AccessMask

    /// Returns the snapshots that the server keeps of the share, the newest first.
    func snapshots() async throws -> [SMBSnapshot]

    /// Returns the capacity of the file system that holds `path`.
    ///
    /// - Parameter path: A path on the file system. An empty path is the share root.
    func filesystemStat(path: String) async throws -> SMBFilesystemStat

    /// Compares two remote files block by block.
    ///
    /// - Parameters:
    ///   - pathA: The first file.
    ///   - pathB: The second file.
    ///   - scan: The order in which the blocks are compared.
    ///   - maximumBlockSize: The largest block to compare, in bytes.
    ///   - minimumCoverage: The fraction of the file, in `0 < minimumCoverage <= 1`, to compare before declaring the
    /// files equal.
    /// - Returns: Whether every compared block matches. `false` when either path is missing or not a regular file.
    func compareFiles(
        _ pathA: String,
        _ pathB: String,
        scan: SMBClient.FileCompareScan,
        maximumBlockSize: FileSize,
        minimumCoverage: Double
    ) async throws -> Bool

    /// Compares a local file with a remote one, block by block.
    ///
    /// - Parameters:
    ///   - local: The local file.
    ///   - remote: The remote file.
    ///   - scan: The order in which the blocks are compared.
    ///   - maximumBlockSize: The largest block to compare, in bytes.
    ///   - minimumCoverage: The fraction of the file, in `0 < minimumCoverage <= 1`, to compare before declaring the
    /// files equal.
    /// - Returns: Whether every compared block matches. `false` when either file is missing or not a regular file.
    func compareFiles(
        local: URL,
        remote: String,
        scan: SMBClient.FileCompareScan,
        maximumBlockSize: FileSize,
        minimumCoverage: Double
    ) async throws -> Bool

    // MARK: File and directory operations

    /// Creates a directory.
    ///
    /// An existing directory at `path` succeeds without error; an existing file or link throws
    /// ``SMBFileTransferErrors/remotePathIsAFile(path:)``.
    ///
    /// - Parameters:
    ///   - path: The directory path.
    ///   - makePath: Whether to create missing parent directories.
    func createDirectory(path: String, makePath: Bool) async throws

    /// Renames or moves an item.
    ///
    /// - Parameters:
    ///   - oldPath: The current path.
    ///   - newPath: The new path.
    ///   - overwrite: Whether to replace an existing file at `newPath`, in one step for other clients. When `false`, an
    /// existing item there is an error. Replacing a directory, or a file the server refuses to replace, always is.
    func rename(from oldPath: String, to newPath: String, overwrite: Bool) async throws

    /// Deletes a file or link.
    func deleteFile(path: String) async throws

    /// Deletes an empty directory.
    func deleteDirectory(path: String) async throws

    /// Deletes a file, a link, or a directory with everything in it. Missing paths are treated as a no-op.
    func delete(path: String) async throws

    /// Truncates or extends a file.
    func truncateFile(path: String, toSize newSize: FileSize) async throws

    /// Changes the dates of a file or directory. A `nil` date is left as it is.
    func changeDate(path: String, creation: Date?, modification: Date?, change: Date?, access: Date?) async throws

    /// Changes the Windows attributes of a file or directory.
    ///
    /// - Parameters:
    ///   - path: The path of the item.
    ///   - change: Receives the current attributes and returns the new ones.
    func changeAttributes(path: String, _ change: (SMBStat.Attributes) -> SMBStat.Attributes) async throws

    /// Sets the owner, group, or access-control list of an item. A `nil` component is left as it is.
    func setSecurityDescriptor(_ descriptor: SMBSecurityDescriptor, path: String) async throws

    /// Copies a file on the server, without transferring it to the client.
    ///
    /// - Parameters:
    ///   - sourcePath: The file to copy.
    ///   - destinationPath: The file to create.
    ///   - overwrite: Whether to replace an existing destination.
    ///   - continuation: Follows the copy, and decides whether it goes on.
    func copyFile(
        from sourcePath: String,
        to destinationPath: String,
        overwrite: Bool,
        continuation: @escaping SMBClient.TransferProgress
    ) async throws

    // MARK: Links

    /// Returns the destination of a symbolic link.
    ///
    /// - Parameters:
    ///   - path: The path of the link.
    ///   - bufferSize: The most bytes the destination may take.
    func followLink(path: String, bufferSize: FileSize) async throws -> String

    /// Creates a symbolic link.
    ///
    /// - Parameters:
    ///   - path: The path of the link.
    ///   - destination: Where the link points.
    ///   - isDirectory: Whether the link is to a directory, or `nil` to look the destination up.
    ///   - isAbsolute: Whether `destination` is absolute.
    func createSymLink(path: String, destination: String, isDirectory: Bool?, isAbsolute: Bool) async throws

    /// Creates a hard link to an existing file.
    ///
    /// - Parameters:
    ///   - path: The path of the new link.
    ///   - existingPath: The file it links to.
    func createHardLink(path: String, existingPath: String) async throws

    // MARK: Files

    /// Opens a file.
    ///
    /// - Parameters:
    ///   - flags: What to open the file for, and whether to create or truncate it.
    ///   - path: The path of the file.
    ///   - stream: The named stream to open, or `nil` for the contents of the file.
    ///   - sharing: What others may do with the file while it is open.
    ///   - opLock: The opportunistic lock to request.
    func openFile(
        _ flags: SMBFile.OpenFlags,
        path: String,
        stream: String?,
        sharing: SMBFile.Sharing,
        opLock: SMBFile.OpLock
    ) async throws -> File

    /// Reads a whole file into memory.
    ///
    /// - Parameters:
    ///   - path: The path of the file.
    ///   - blockSize: The preferred block size, or `nil` for the client's default.
    func loadFile(path: String, blockSize: FileSize?) async throws -> Data

    /// Writes data to a file.
    ///
    /// - Parameters:
    ///   - data: The bytes to write.
    ///   - path: The path of the file.
    ///   - flags: How to open the file. They must include ``SMBFile/OpenFlags/write``.
    ///   - blockSize: The preferred block size, or `nil` for the client's default.
    func dumpToFile(_ data: Data, path: String, flags: SMBFile.OpenFlags, blockSize: FileSize?) async throws

    // MARK: Transfers

    /// Uploads a local file.
    ///
    /// See ``SMBClient/upload(from:to:resume:overwrite:atomic:makePath:bufferSize:continuation:)``.
    func upload(
        from localURL: URL,
        to remotePath: String,
        resume: Bool,
        overwrite: Bool,
        atomic: Bool,
        makePath: Bool,
        bufferSize: FileSize?,
        continuation: @escaping SMBClient.TransferProgress
    ) async throws

    /// Downloads a remote file to a local file.
    ///
    /// See ``SMBClient/download(from:to:resume:overwrite:atomic:bufferSize:continuation:)``.
    func download(
        from remotePath: String,
        to localURL: URL,
        resume: Bool,
        overwrite: Bool,
        atomic: Bool,
        bufferSize: FileSize?,
        continuation: @escaping SMBClient.TransferProgress
    ) async throws

    /// Uploads the contents of an input stream.
    ///
    /// See
    /// ``SMBClient/upload(from:to:length:startFromFileOffset:overwrite:atomic:makePath:bufferSize:continuation:)``.
    nonisolated(nonsending) func upload(
        from stream: InputStream,
        to remotePath: String,
        length: FileSize?,
        startFromFileOffset: FileOffset,
        overwrite: Bool,
        atomic: Bool,
        makePath: Bool,
        bufferSize: FileSize?,
        continuation: @escaping SMBClient.TransferProgress
    ) async throws

    /// Downloads a remote file into an output stream.
    ///
    /// See ``SMBClient/download(from:to:startFromFileOffset:bufferSize:continuation:)``.
    nonisolated(nonsending) func download(
        from remotePath: String,
        to stream: OutputStream,
        startFromFileOffset: FileOffset,
        bufferSize: FileSize?,
        continuation: @escaping SMBClient.TransferProgress
    ) async throws
}

// MARK: - Shorter forms

public extension SMBClientProtocol {
    /// Connects to a share with the default configuration.
    init(_ server: SMBLocation, share: String, credentials: SMBCredentials? = nil) async throws {
        try await self.init(server, share: share, credentials: credentials, configuration: SMBConfiguration())
    }

    /// Lists the visible disk shares of a server, with the default configuration.
    static func listShares(_ server: SMBLocation, credentials: SMBCredentials? = nil) async throws -> [SMBShare] {
        try await listShares(
            server,
            credentials: credentials,
            configuration: SMBConfiguration(),
            includeHidden: false,
            detail: .standard
        )
    }

    /// Lists the entries of the share root, non-recursively.
    func listDirectory() async throws -> [SMBDirectory.Entry] {
        try await listDirectory(path: "", recursive: false, followLinks: false)
    }

    /// Lists the entries of a directory, non-recursively.
    func listDirectory(path: String) async throws -> [SMBDirectory.Entry] {
        try await listDirectory(path: path, recursive: false, followLinks: false)
    }

    /// Lists the entries of a directory, without entering the directories that symbolic links lead to.
    func listDirectory(path: String, recursive: Bool) async throws -> [SMBDirectory.Entry] {
        try await listDirectory(path: path, recursive: recursive, followLinks: false)
    }

    /// Lists the entries of the share root.
    func listDirectory(recursive: Bool) async throws -> [SMBDirectory.Entry] {
        try await listDirectory(path: "", recursive: recursive, followLinks: false)
    }

    /// Lists the entries of the share root whose names match a pattern.
    func listDirectory(matching pattern: String) async throws -> [SMBDirectory.Entry] {
        try await listDirectory(path: "", matching: pattern)
    }

    /// Returns the capacity of the file system that holds the share root.
    func filesystemStat() async throws -> SMBFilesystemStat {
        try await filesystemStat(path: "")
    }

    /// Compares two remote files completely, in blocks of up to 1 MiB.
    func compareFiles(_ pathA: String, _ pathB: String) async throws -> Bool {
        try await compareFiles(
            pathA,
            pathB,
            scan: .bisection,
            maximumBlockSize: 1024 * 1024,
            minimumCoverage: 1.0
        )
    }

    /// Compares a local file with a remote one completely, in blocks of up to 1 MiB.
    func compareFiles(local: URL, remote: String) async throws -> Bool {
        try await compareFiles(
            local: local,
            remote: remote,
            scan: .bisection,
            maximumBlockSize: 1024 * 1024,
            minimumCoverage: 1.0
        )
    }

    /// Creates a directory, whose parent must exist.
    func createDirectory(path: String) async throws {
        try await createDirectory(path: path, makePath: false)
    }

    /// Renames or moves an item. An existing item at `newPath` is an error.
    func rename(from oldPath: String, to newPath: String) async throws {
        try await rename(from: oldPath, to: newPath, overwrite: false)
    }

    /// Copies a file on the server, without following its progress.
    func copyFile(from sourcePath: String, to destinationPath: String, overwrite: Bool = false) async throws {
        try await copyFile(from: sourcePath, to: destinationPath, overwrite: overwrite) { _, _, _, _ in true }
    }

    /// Copies a file on the server to a new file.
    func copyFile(
        from sourcePath: String,
        to destinationPath: String,
        continuation: @escaping SMBClient.TransferProgress
    ) async throws {
        try await copyFile(from: sourcePath, to: destinationPath, overwrite: false, continuation: continuation)
    }

    /// Returns the destination of a symbolic link, of up to 16 KiB.
    func followLink(path: String) async throws -> String {
        try await followLink(path: path, bufferSize: 16384)
    }

    /// Creates a relative symbolic link, looking its destination up to tell whether it is a directory.
    func createSymLink(path: String, destination: String) async throws {
        try await createSymLink(path: path, destination: destination, isDirectory: nil, isAbsolute: false)
    }

    /// Opens a file without an opportunistic lock.
    func openFile(_ flags: SMBFile.OpenFlags, path: String) async throws -> File {
        try await openFile(flags, path: path, stream: nil, sharing: [.read, .write], opLock: .none)
    }

    /// Opens a file with an opportunistic lock.
    func openFile(_ flags: SMBFile.OpenFlags, path: String, opLock: SMBFile.OpLock) async throws -> File {
        try await openFile(flags, path: path, stream: nil, sharing: [.read, .write], opLock: opLock)
    }

    /// Opens a named stream of a file, or the contents of the file if `stream` is `nil`.
    func openFile(_ flags: SMBFile.OpenFlags, path: String, stream: String?) async throws -> File {
        try await openFile(flags, path: path, stream: stream, sharing: [.read, .write], opLock: .none)
    }

    /// Opens a file, letting others do with it only what `sharing` says.
    func openFile(_ flags: SMBFile.OpenFlags, path: String, sharing: SMBFile.Sharing) async throws -> File {
        try await openFile(flags, path: path, stream: nil, sharing: sharing, opLock: .none)
    }

    /// Reads a whole file into memory, in blocks of the client's default size.
    func loadFile(path: String) async throws -> Data {
        try await loadFile(path: path, blockSize: nil)
    }

    /// Writes data to a file, creating it or replacing its contents.
    func dumpToFile(_ data: Data, path: String) async throws {
        try await dumpToFile(data, path: path, flags: [.write, .create, .truncate], blockSize: nil)
    }

    /// Uploads a local file without reporting progress.
    ///
    /// See ``SMBClient/upload(from:to:resume:overwrite:atomic:makePath:bufferSize:continuation:)``.
    func upload(
        from localURL: URL,
        to remotePath: String,
        resume: Bool = false,
        overwrite: Bool = false,
        atomic: Bool = true,
        makePath: Bool = true,
        bufferSize: FileSize? = nil
    ) async throws {
        try await upload(
            from: localURL,
            to: remotePath,
            resume: resume,
            overwrite: overwrite,
            atomic: atomic,
            makePath: makePath,
            bufferSize: bufferSize
        ) { _, _, _, _ in true }
    }

    /// Uploads a local file in blocks of the client's default size, creating missing parent directories.
    ///
    /// See ``SMBClient/upload(from:to:resume:overwrite:atomic:makePath:bufferSize:continuation:)``.
    func upload(
        from localURL: URL,
        to remotePath: String,
        resume: Bool = false,
        overwrite: Bool = false,
        atomic: Bool = true,
        continuation: @escaping SMBClient.TransferProgress
    ) async throws {
        try await upload(
            from: localURL,
            to: remotePath,
            resume: resume,
            overwrite: overwrite,
            atomic: atomic,
            makePath: true,
            bufferSize: nil,
            continuation: continuation
        )
    }

    /// Downloads a remote file to a local file without reporting progress.
    ///
    /// See ``SMBClient/download(from:to:resume:overwrite:atomic:bufferSize:continuation:)``.
    func download(
        from remotePath: String,
        to localURL: URL,
        resume: Bool = false,
        overwrite: Bool = false,
        atomic: Bool = true,
        bufferSize: FileSize? = nil
    ) async throws {
        try await download(
            from: remotePath,
            to: localURL,
            resume: resume,
            overwrite: overwrite,
            atomic: atomic,
            bufferSize: bufferSize
        ) { _, _, _, _ in true }
    }

    /// Downloads a remote file to a local file in blocks of the client's default size.
    ///
    /// See ``SMBClient/download(from:to:resume:overwrite:atomic:bufferSize:continuation:)``.
    func download(
        from remotePath: String,
        to localURL: URL,
        resume: Bool = false,
        overwrite: Bool = false,
        atomic: Bool = true,
        continuation: @escaping SMBClient.TransferProgress
    ) async throws {
        try await download(
            from: remotePath,
            to: localURL,
            resume: resume,
            overwrite: overwrite,
            atomic: atomic,
            bufferSize: nil,
            continuation: continuation
        )
    }
}
