import Foundation

/// An open file on an SMB share.
///
/// ``SMBFile`` is the implementation that talks to a server. Write code against this protocol to run it with another
/// one, such as a test double.
///
/// Using a handle after its ``close()``, or after its client's, is an ``SMBMisuseError``: a debug build stops with an
/// assertion failure, and a release build throws it.
public protocol SMBFileProtocol: Identifiable, Sendable, AnyObject {
    /// The path used to open the file, relative to the share root.
    var path: String { get }

    /// The named stream the file was opened on, or `nil` for its contents.
    var stream: String? { get }

    // MARK: Position and I/O

    /// Moves the current file offset.
    ///
    /// The offset is added to `origin`, so it only moves forward from there. To move backwards, compute the position
    /// and seek to it from ``SMBFile/SeekOrigin/start``.
    ///
    /// - Parameters:
    ///   - offset: The number of bytes past `origin` to move to.
    ///   - origin: The origin from which `offset` is interpreted.
    /// - Returns: The resulting absolute file offset.
    @discardableResult func seek(offset: FileOffset, from origin: SMBFile.SeekOrigin) async throws -> FileOffset

    /// Reads up to `upTo` bytes from the current file offset, and moves the offset past them.
    ///
    /// - Parameters:
    ///   - upTo: The maximum number of bytes to read. Must be greater than zero.
    ///   - blockSize: The preferred transfer block size, or `nil` for the client's default.
    /// - Returns: The bytes read, or `nil` at the end of the file.
    func read(upTo: FileSize, blockSize: FileSize?) async throws -> Data?

    /// Reads from the current file offset to the end of the file.
    ///
    /// - Parameter blockSize: The preferred transfer block size, or `nil` for the client's default.
    /// - Returns: The bytes read, or `nil` when already at the end of the file.
    func readAll(blockSize: FileSize?) async throws -> Data?

    /// Reads up to `upTo` bytes starting at `offset`, without using or moving the current file offset.
    ///
    /// - Parameters:
    ///   - upTo: The maximum number of bytes to read. Must be greater than zero.
    ///   - offset: The file offset at which reading starts.
    ///   - blockSize: The preferred transfer block size, or `nil` for the client's default.
    /// - Returns: The bytes read, fewer than `upTo` when the end of the file is reached, or `nil` when `offset` is at
    /// or past the end of the file.
    func pread(upTo: FileSize, at offset: FileOffset, blockSize: FileSize?) async throws -> Data?

    /// Writes `data` at the current file offset, and moves the offset past it.
    ///
    /// - Parameters:
    ///   - data: The bytes to write.
    ///   - blockSize: The preferred transfer block size, or `nil` for the client's default.
    /// - Returns: The number of bytes written.
    @discardableResult func write(_ data: Data, blockSize: FileSize?) async throws -> FileSize

    /// Writes `data` starting at `offset`, without using or moving the current file offset.
    ///
    /// - Parameters:
    ///   - data: The bytes to write.
    ///   - offset: The file offset at which writing starts.
    ///   - blockSize: The preferred transfer block size, or `nil` for the client's default.
    /// - Returns: The number of bytes written.
    @discardableResult func pwrite(
        _ data: Data,
        at offset: FileOffset,
        blockSize: FileSize?
    ) async throws -> FileSize

    /// Asks the server to flush the file to stable storage.
    func fsync() async throws

    // MARK: Lifecycle

    /// Closes the file handle. Calling it more than once is allowed.
    func close() async throws

    /// Whether the file handle is closed, or its client is.
    var closed: Bool { get }

    // MARK: Attributes

    /// The metadata of the open file.
    var stat: SMBStat { get async throws }

    /// Truncates or extends the file.
    ///
    /// - Parameter newSize: The size the file is given.
    func truncate(toSize newSize: FileSize) async throws

    // MARK: Sparse files

    /// Marks the file as sparse, or as not sparse. The parts of a sparse file that were never written, or that
    /// ``zero(_:)`` cleared, take no space on the server.
    func setSparse(_ isSparse: Bool) async throws

    /// Fills a range of the file with zeros, without sending them. The size of the file stays the same.
    func zero(_ range: Range<FileOffset>) async throws

    /// Returns the parts of the file that take space on the server, in ascending order. The others read as zeros.
    ///
    /// - Parameter range: The part of the file to look at, or `nil` for all of it.
    func allocatedRanges(in range: Range<FileOffset>?) async throws -> [Range<FileOffset>]

    // MARK: Locks

    /// Acquires a byte-range lock on the file.
    ///
    /// - Parameters:
    ///   - mode: Whether the lock is shared or exclusive.
    ///   - nonBlocking: Whether to fail at once when the lock conflicts with another, instead of waiting.
    ///   - range: The byte range to lock, or `nil` for the whole file.
    func lock(_ mode: SMBFile.LockMode, nonBlocking: Bool, range: Range<FileOffset>?) async throws

    /// Releases a byte-range lock. The range must be exactly the one locked.
    ///
    /// - Parameter range: The byte range to unlock, or `nil` for a lock of the whole file.
    func unlock(range: Range<FileOffset>?) async throws
}

public extension SMBFileProtocol {
    /// Reads up to `upTo` bytes from the current file offset, in blocks of the client's default size.
    func read(upTo: FileSize) async throws -> Data? {
        try await read(upTo: upTo, blockSize: nil)
    }

    /// Reads from the current file offset to the end of the file, in blocks of the client's default size.
    func readAll() async throws -> Data? {
        try await readAll(blockSize: nil)
    }

    /// Reads up to `upTo` bytes starting at `offset`, in blocks of the client's default size.
    func pread(upTo: FileSize, at offset: FileOffset) async throws -> Data? {
        try await pread(upTo: upTo, at: offset, blockSize: nil)
    }

    /// Writes `data` at the current file offset, in blocks of the client's default size.
    @discardableResult func write(_ data: Data) async throws -> FileSize {
        try await write(data, blockSize: nil)
    }

    /// Writes `data` starting at `offset`, in blocks of the client's default size.
    @discardableResult func pwrite(_ data: Data, at offset: FileOffset) async throws -> FileSize {
        try await pwrite(data, at: offset, blockSize: nil)
    }

    /// Returns the parts of the whole file that take space on the server.
    func allocatedRanges() async throws -> [Range<FileOffset>] {
        try await allocatedRanges(in: nil)
    }

    /// Locks the whole file.
    func lock(_ mode: SMBFile.LockMode, nonBlocking: Bool) async throws {
        try await lock(mode, nonBlocking: nonBlocking, range: nil)
    }

    /// Releases a lock of the whole file.
    func unlock() async throws {
        try await unlock(range: nil)
    }
}
