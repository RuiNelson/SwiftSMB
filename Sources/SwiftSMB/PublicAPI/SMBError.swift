#if canImport(Android)
    import Android
#endif
import Foundation

/// Errors thrown by the public SMB API.
public enum SMBError: Swift.Error, LocalizedError, Equatable, Hashable, CustomStringConvertible, Sendable {
    /// A `libsmb2` context could not be created.
    case contextCreationFailed

    /// The connection was closed while the operation was in progress.
    case connectionClosed

    /// An invalid argument was supplied to the API.
    case invalidArgument(InvalidArgumentReason, operation: String)

    /// A POSIX error occurred.
    case posix(code: Int32, operation: String, message: String)

    /// An SMB NT status error occurred.
    case ntStatus(SMBStatus, posixCode: Int32?, operation: String, message: String)

    /// An error occurred without a more specific classification.
    case unknown(operation: String, message: String)

    var posixErrorLocalizedDescription: String? {
        switch self {
        case let .posix(code, operation: _, message: _):
            guard let posixErrorCode = POSIXErrorCode(rawValue: code) else {
                return nil
            }
            return POSIXError(posixErrorCode).localizedDescription
        default:
            return nil
        }
    }

    /// A human-readable description of the error.
    public var description: String {
        switch self {
        case .contextCreationFailed:
            return "Failed to create SMB context"
        case .connectionClosed:
            return "Connection was closed"
        case let .invalidArgument(reason, operation):
            return Self.describe("Invalid argument", operation: operation, message: reason.description)
        case let .posix(code, operation, message):
            var label = "POSIX error errno=\(code)"
            if let posixErrorLocalizedDescription {
                label += " (\(posixErrorLocalizedDescription))"
            }
            return Self.describe(label, operation: operation, message: message)
        case let .ntStatus(status, posixCode, operation, message):
            var label = "SMB status \(status.description)"
            if let posixCode {
                label += " errno=\(posixCode)"
            }
            return Self.describe(label, operation: operation, message: message)
        case let .unknown(operation, message):
            return Self.describe("Unknown SMB error", operation: operation, message: message)
        }
    }

    public var errorDescription: String? {
        description
    }

    /// The SMB NT status associated with this error, if it is an ``ntStatus(_:posixCode:operation:message:)`` error.
    public var ntStatus: SMBStatus? {
        switch self {
        case let .ntStatus(status, _, _, _):
            status
        default:
            nil
        }
    }

    /// The POSIX error code that corresponds to this error, if there is one.
    ///
    /// POSIX errors report their own code, and SMB status errors report the code `libsmb2` maps their status to, such
    /// as `ENOENT` for ``SMBStatus/objectNameNotFound``. A closed connection reports `ENOTCONN`, an invalid argument
    /// `EINVAL`, and a failed context creation `ENOMEM`.
    public var posixCode: Int32? {
        switch self {
        case .contextCreationFailed:
            ENOMEM
        case .connectionClosed:
            ENOTCONN
        case .invalidArgument:
            EINVAL
        case let .posix(code, _, _):
            code
        case let .ntStatus(status, posixCode, _, _):
            posixCode ?? Self.mappedPOSIXCode(ntStatus: status.rawValue)
        case .unknown:
            nil
        }
    }

    /// The operation that produced this error, if available.
    public var operation: String? {
        switch self {
        case let .invalidArgument(_, operation),
             let .posix(_, operation, _),
             let .ntStatus(_, _, operation, _),
             let .unknown(operation, _):
            operation
        case .contextCreationFailed, .connectionClosed:
            nil
        }
    }

    /// The human-readable detail message for this error, if available.
    public var message: String? {
        switch self {
        case let .invalidArgument(reason, _):
            reason.description
        case let .posix(_, _, message),
             let .ntStatus(_, _, _, message),
             let .unknown(_, message):
            message
        case .contextCreationFailed, .connectionClosed:
            nil
        }
    }

    /// Whether the error indicates that the requested path or entry does not exist.
    public var isNotFound: Bool {
        switch self {
        case let .ntStatus(status, _, _, _):
            status == .noSuchFile || status == .objectNameNotFound || status == .objectPathNotFound
        case let .posix(code, _, _):
            code == POSIXErrorCode.ENOENT.rawValue
        default:
            false
        }
    }

    /// Whether the error indicates that the server denied access.
    public var isAccessDenied: Bool {
        switch self {
        case let .ntStatus(status, _, _, _):
            status == .accessDenied || status == .logonFailure || status == .privilegeNotHeld
        case let .posix(code, _, _):
            code == POSIXErrorCode.EACCES.rawValue || code == POSIXErrorCode.EPERM.rawValue
        default:
            false
        }
    }

    /// Whether the error indicates that an item already exists at the target path.
    public var isAlreadyExists: Bool {
        switch self {
        case let .ntStatus(status, _, _, _):
            status == .objectNameCollision
        case let .posix(code, _, _):
            code == POSIXErrorCode.EEXIST.rawValue
        default:
            false
        }
    }

    /// Builds a concise error message.
    private static func describe(_ label: String, operation: String, message: String) -> String {
        if message.isEmpty {
            return "\(label) in \(operation)"
        }
        return "\(label) in \(operation): \(message)"
    }
}
