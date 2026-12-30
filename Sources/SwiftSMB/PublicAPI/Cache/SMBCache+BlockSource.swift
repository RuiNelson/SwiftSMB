public extension SMBCache {
    /// Where bytes handed to an ``SMBBlockLevelReadCache`` came from, so the cache can decide whether and how to keep
    /// them.
    enum BlockSource: Hashable, Sendable {
        /// Downloaded from the server.
        case download

        /// Uploaded to the server and acknowledged by it.
        case upload
    }
}
