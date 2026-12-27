/// A stat answered by an ``SMBBlockLevelReadCache``.
public enum SMBCachedStat: Equatable, CustomDebugStringConvertible, Sendable {
    /// An entry exists at the path, with this metadata.
    case exists(SMBStat)

    /// Nothing exists at the path.
    case doesNotExist

    public var debugDescription: String {
        switch self {
        case let .exists(stat): "SMBCachedStat.exists(\(stat.debugDescription))"
        case .doesNotExist: "SMBCachedStat.doesNotExist"
        }
    }
}
