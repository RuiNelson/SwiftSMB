/// A stat answered by an ``SMBBlockLevelReadCache``.
public enum SMBCachedStat: Equatable, Sendable {
    /// An entry exists at the path, with this metadata.
    case exists(SMBStat)

    /// Nothing exists at the path.
    case doesNotExist
}
