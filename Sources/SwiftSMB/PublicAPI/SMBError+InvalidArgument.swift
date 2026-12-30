import Foundation

public extension SMBError {
    /// The reason an invalid argument was rejected before sending a request to the server.
    enum InvalidArgumentReason: Equatable, Hashable, CustomStringConvertible, Sendable {
        /// A string contains a NUL character and would be truncated when passed to a C function.
        case stringContainsNUL

        /// The percent escapes in a part of a URL don't give valid UTF-8. The value is that part, with its escapes.
        case invalidPercentEncoding(String)

        /// The server in a URL does not have a valid host and port. The value is that part, with its escapes.
        case invalidServer(String)

        /// The share name does not conform to SMB share naming rules.
        case invalidShareName(String)

        /// A path was empty where a non-empty share-relative path is required.
        case pathMustNotBeEmpty

        /// A path did not contain at least one path component.
        case pathMustContainAtLeastOneComponent

        /// A path component is invalid under the configured ``SMBConfiguration/PathValidation`` rules.
        case invalidPathComponent(String)

        /// A stream name is empty, longer than 255 UTF-16 code units, or contains `/`, `\`, `:` or a NUL.
        case invalidStreamName(String)

        /// A pattern for names is empty, longer than 255 UTF-16 code units, or contains a character that no name can
        /// have other than `*` and `?`.
        case invalidPattern(String)

        /// A path is longer than the 32,760 UTF-16 code units SMB allows ([MS-FSCC] 2.1.5). The value is its length.
        case pathTooLong(Int)

        /// The open flags included neither ``SMBFile/OpenFlags/read`` nor ``SMBFile/OpenFlags/write``.
        case openFlagsMustIncludeReadOrWrite

        /// A copy that overwrites its destination was asked to copy a file onto itself, which would empty it.
        case sourceAndDestinationAreTheSameFile

        /// The remote file is shorter than the requested resume offset.
        case remoteFileShorterThanResumeOffset

        /// The local file is shorter than the requested resume offset.
        case localFileShorterThanResumeOffset

        /// The resume offset is past the end of the local source file.
        case offsetBeyondEndOfLocalFile

        /// The size of the local file could not be read from its attributes.
        case unableToDetermineLocalFileSize

        /// The byte-range lock range is invalid.
        case invalidLockRange(String)

        /// The security descriptor has no owner, group, or DACL component to update.
        case securityDescriptorHasNoComponents

        /// The SID identifier authority exceeds 48 bits.
        case securityIdentifierAuthorityOutOfRange

        /// The SID has more than the 15 subauthorities SMB supports.
        case securityIdentifierHasTooManySubauthorities(Int)

        /// The ACL has more entries than SMB supports.
        case accessControlListHasTooManyEntries(Int)

        /// The client reads a snapshot, which cannot be changed, nor watched for changes. See ``SMBClient/fork(at:)``.
        case snapshotCannotChange

        /// The lease acknowledgement attempts to retain caching rights that the break revoked.
        case leaseAcknowledgementAddsCaching(String)

        /// A human-readable description of the reason.
        public var description: String {
            switch self {
            case .stringContainsNUL:
                "String must not contain NUL characters"
            case let .invalidPercentEncoding(component):
                "The percent escapes of '\(component)' are not valid UTF-8"
            case let .invalidServer(server):
                "Invalid server '\(server)'"
            case let .invalidShareName(share):
                "Invalid share name '\(share)'"
            case .pathMustNotBeEmpty:
                "Path must not be empty"
            case .pathMustContainAtLeastOneComponent:
                "Path must contain at least one component"
            case let .invalidPathComponent(component):
                "Invalid path component '\(component)'"
            case let .invalidStreamName(name):
                "Invalid stream name '\(name)'"
            case let .invalidPattern(pattern):
                "Invalid pattern '\(pattern)'"
            case let .pathTooLong(length):
                "Path is \(length) UTF-16 code units long, more than the \(SMBPathValidation.maximumPathLength) SMB allows"
            case .openFlagsMustIncludeReadOrWrite:
                "Open flags must include read or write"
            case .sourceAndDestinationAreTheSameFile:
                "Source and destination are the same file"
            case .remoteFileShorterThanResumeOffset:
                "Remote file is shorter than the requested resume offset"
            case .localFileShorterThanResumeOffset:
                "Local file is shorter than the requested resume offset"
            case .offsetBeyondEndOfLocalFile:
                "Offset is beyond the end of the local file"
            case .unableToDetermineLocalFileSize:
                "Unable to determine local file size"
            case let .invalidLockRange(reason):
                "Invalid lock range: \(reason)"
            case .securityDescriptorHasNoComponents:
                "Security descriptor has no components to update"
            case .securityIdentifierAuthorityOutOfRange:
                "Security identifier authority must fit in 48 bits"
            case let .securityIdentifierHasTooManySubauthorities(count):
                "Security identifier has \(count) subauthorities; SMB supports at most 15"
            case let .accessControlListHasTooManyEntries(count):
                "Access-control list has \(count) entries; SMB supports at most \(UInt16.max)"
            case .snapshotCannotChange:
                "A snapshot cannot be changed, nor watched for changes"
            case let .leaseAcknowledgementAddsCaching(state):
                "Lease acknowledgement keeps caching the break took away: \(state)"
            }
        }
    }
}
