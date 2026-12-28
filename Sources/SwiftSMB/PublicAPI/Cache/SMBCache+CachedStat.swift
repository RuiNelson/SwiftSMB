public extension SMBCache {
    /// A stat answered by an ``SMBBlockLevelReadCache``.
    enum CachedStat: Equatable, Sendable {
        /// An entry exists at the path, with this metadata.
        case exists(SMBStat)

        /// Nothing exists at the path.
        case doesNotExist
    }
}
