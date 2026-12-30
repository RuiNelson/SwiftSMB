import Foundation

/// Errors of uploads, downloads, copies, and file operations that are about the files themselves.
///
/// Failures of the server or the connection throw ``SMBError`` instead.
public enum SMBFileTransferErrors: Swift.Error, LocalizedError, CustomStringConvertible, Equatable, Hashable, Sendable {
    /// The progress callback asked to stop.
    case transferCancelled

    /// The local file to upload does not exist.
    case localFileNotFound

    /// The local destination already exists, and the download was not asked to resume or overwrite it.
    case localFileAlreadyExists(path: String)

    /// The server accepted fewer bytes than were sent.
    case shortWrite(expected: FileSize, actual: FileSize)

    /// The source ended before the expected transfer length was read.
    case shortRead(expected: FileSize, actual: FileSize)

    /// The remote file does not exist, or is not a regular file.
    case remoteFileNotFound(path: String)

    /// The remote directory does not exist.
    case remoteDirectoryNotFound(path: String)

    /// The remote destination already exists, and the operation was not asked to resume or overwrite it.
    case remoteFileAlreadyExists(path: String)

    /// The remote path is a directory where a file was required.
    case remotePathIsADirectory(path: String)

    /// The remote path is a file where a directory was required.
    case remotePathIsAFile(path: String)

    /// A human-readable description of the error.
    public var description: String {
        switch self {
        case .transferCancelled:
            "Transfer was cancelled by the progress callback"
        case .localFileNotFound:
            "Local source file does not exist"
        case let .localFileAlreadyExists(path):
            "Local destination already exists at '\(path)'"
        case let .shortWrite(expected, actual):
            "Short write: wrote \(actual) of \(expected) bytes"
        case let .shortRead(expected, actual):
            "Short read: read \(actual) of \(expected) bytes"
        case let .remoteFileNotFound(path):
            "Remote file not found at '\(path)'"
        case let .remoteDirectoryNotFound(path):
            "Remote directory not found at '\(path)'"
        case let .remoteFileAlreadyExists(path):
            "Remote destination already exists at '\(path)'"
        case let .remotePathIsADirectory(path):
            "Remote path '\(path)' is a directory"
        case let .remotePathIsAFile(path):
            "Remote path '\(path)' is a file, not a directory"
        }
    }

    public var errorDescription: String? {
        description
    }
}
