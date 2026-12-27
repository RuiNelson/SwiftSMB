/// A client that routes its reads, writes, and metadata lookups through an attached ``SMBBlockLevelReadCache``.
///
/// A client has at most one cache attached. Files opened while a cache is attached keep using it until they close, even
/// if the client detaches it in the meantime. Clients created with ``SMBClientProtocol/fork()`` while a cache is
/// attached start with the same cache. To run operations without the cache, fork the client and detach the cache from
/// the fork.
///
/// See ``SMBBlockLevelReadCache`` for what the client reports to the cache.
public protocol SMBClientWithCache: Sendable {
    /// Attaches `cache`, replacing any cache already attached.
    ///
    /// Files opened and clients forked from now on use `cache`. Files already open keep the cache they were opened
    /// with.
    ///
    /// - Parameter cache: The cache to attach.
    func attachCache(_ cache: any SMBBlockLevelReadCache)

    /// Detaches the attached cache, if any.
    ///
    /// Files opened from now on use no cache. Files already open keep calling the cache they were opened with until
    /// they close.
    func detachCache()

    /// Whether a cache is attached.
    func hasCacheAttached() -> Bool
}
