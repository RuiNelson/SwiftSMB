/// Where bytes handed to an ``SMBBlockLevelReadCache`` came from, so the cache can decide whether and how to keep
/// them.
public enum SMBCacheBlockSource: Hashable, CustomDebugStringConvertible, Sendable {
    /// Downloaded from the server.
    case download

    /// Uploaded to the server and acknowledged by it.
    case upload

    public var debugDescription: String {
        switch self {
        case .download: "SMBCacheBlockSource.download"
        case .upload: "SMBCacheBlockSource.upload"
        }
    }
}
