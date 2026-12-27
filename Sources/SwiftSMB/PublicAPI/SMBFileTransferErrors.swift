/// Errors of the uploads, downloads and server-side copies that are about the files themselves.
///
/// Failures of the server or the connection throw ``SMBError`` instead.
public enum SMBFileTransferErrors: Error, Equatable, Sendable {
    /// The progress callback asked to stop.
    case transferCancelled

    /// The local file to upload does not exist.
    case localFileNotFound

    /// The local destination already exists, and the download was not asked to resume or overwrite it.
    case localFileAlreadyExists(path: String)

    /// The remote destination already exists, and the upload was not asked to resume or overwrite it.
    case remoteFileAlreadyExists(path: String)

    /// The remote file to download does not exist.
    case remoteFileNotFound(path: String)

    /// The remote path is a directory where a file was required.
    case remotePathIsADirectory(path: String)
}
