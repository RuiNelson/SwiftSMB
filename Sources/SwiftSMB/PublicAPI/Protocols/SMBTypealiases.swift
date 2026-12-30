import Foundation

/// A byte position in a remote file.
public typealias FileOffset = UInt64

/// A size in bytes, of a file, of part of one, or of a file system.
public typealias FileSize = UInt64

public extension SMBClient {
    /// Follows a transfer, and decides whether it goes on.
    ///
    /// The transfer calls it after each block, in order, and waits for it to return before reporting the next one.
    /// Later blocks may already be on their way meanwhile. Its arguments are:
    ///
    /// 1. The bytes transferred so far, not counting those an interrupted transfer had already moved.
    /// 2. The bytes the transfer moves in all, counted the same way. When the length of the source is not known, the
    /// bytes transferred so far.
    /// 3. The size of the block just transferred.
    /// 4. The seconds since the previous call, or since the transfer began.
    ///
    /// It returns `true` to continue, or `false` to stop the transfer, which then throws
    /// ``SMBFileTransferErrors/transferCancelled``. A transfer with nothing to move never calls it.
    typealias TransferProgress = @Sendable (FileSize, FileSize, FileSize, TimeInterval) async -> Bool
}
