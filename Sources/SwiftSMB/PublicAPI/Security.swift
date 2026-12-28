import Foundation

/// Owner, group, and discretionary access-control information for an SMB item.
///
/// ``SMBClient/securityDescriptor(path:)`` reads one, and ``SMBClient/setSecurityDescriptor(_:path:)`` sets the
/// components that are not `nil`. A descriptor that is read, changed and set again loses nothing of the entries it had.
public struct SMBSecurityDescriptor: Equatable, Hashable, Sendable {
    /// A Windows security identifier (SID), such as `S-1-1-0`.
    public struct SID: Equatable, Hashable, CustomStringConvertible, Sendable {
        /// The SID format revision.
        public let revision: UInt8

        /// The 48-bit identifier authority.
        public let identifierAuthority: UInt64

        /// The relative identifiers that form the rest of the SID.
        public let subauthorities: [UInt32]

        /// The well-known Everyone SID (`S-1-1-0`).
        public static let everyone = SID(identifierAuthority: 1, subauthorities: [0])

        /// Creates a security identifier.
        ///
        /// Validation of the 48-bit authority and the SMB maximum subauthority count occurs when the SID is sent.
        public init(revision: UInt8 = 1, identifierAuthority: UInt64, subauthorities: [UInt32]) {
            self.revision = revision
            self.identifierAuthority = identifierAuthority
            self.subauthorities = subauthorities
        }

        /// Parses a Windows SID from its canonical string form, such as `S-1-1-0` or
        /// `S-1-5-21-3623811015-3361044348-30300820-1013`.
        ///
        /// - Parameter string: The string to parse.
        /// - Returns: `nil` if `string` is not a valid canonical SID string.
        public init?(_ string: String) {
            // The integer initializers also take a sign.
            guard !string.utf8.contains(UInt8(ascii: "+")) else { return nil }
            let parts = string.split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count >= 3, parts[0] == "S" || parts[0] == "s", let revision = UInt8(parts[1]) else {
                return nil
            }
            let authorityText = parts[2]
            let authority: UInt64
            if authorityText.hasPrefix("0x") || authorityText.hasPrefix("0X") {
                guard let parsed = UInt64(authorityText.dropFirst(2), radix: 16),
                      parsed <= 0xFFFF_FFFF_FFFF else {
                    return nil
                }
                authority = parsed
            }
            else {
                guard let parsed = UInt64(authorityText), parsed <= 0xFFFF_FFFF_FFFF else {
                    return nil
                }
                authority = parsed
            }
            var subauthorities: [UInt32] = []
            subauthorities.reserveCapacity(parts.count - 3)
            for part in parts.dropFirst(3) {
                guard let value = UInt32(part) else {
                    return nil
                }
                subauthorities.append(value)
            }
            self.init(revision: revision, identifierAuthority: authority, subauthorities: subauthorities)
        }

        /// The canonical Windows SID notation, such as `S-1-1-0`.
        public var description: String {
            // Always 12 hexadecimal digits (MS-DTYP 2.4.2.1).
            let hexadecimal = String(identifierAuthority, radix: 16, uppercase: false)
            let authorityText = identifierAuthority > UInt32.max
                ? "0x" + String(repeating: "0", count: max(12 - hexadecimal.count, 0)) + hexadecimal
                : String(identifierAuthority)
            let prefix = "S-\(revision)-\(authorityText)"
            guard !subauthorities.isEmpty else { return prefix }
            return prefix + "-" + subauthorities.map(String.init).joined(separator: "-")
        }

        var bridgeValue: Bridge.SecurityIdentifier {
            .init(
                revision: revision,
                identifierAuthority: identifierAuthority,
                subauthorities: subauthorities
            )
        }

        init(_ bridgeValue: Bridge.SecurityIdentifier) {
            self.init(
                revision: bridgeValue.revision,
                identifierAuthority: bridgeValue.identifierAuthority,
                subauthorities: bridgeValue.subauthorities
            )
        }
    }

    /// Access rights carried by an access-control entry.
    public struct AccessMask: OptionSet, Equatable, Hashable, Sendable {
        /// The access-mask bits sent to the server.
        public let rawValue: UInt32

        /// Permission to read file data or list a directory.
        public static let readData = AccessMask(rawValue: 0x0000_0001)
        /// Permission to write file data or create a file in a directory.
        public static let writeData = AccessMask(rawValue: 0x0000_0002)
        /// Permission to append file data or create a subdirectory.
        public static let appendData = AccessMask(rawValue: 0x0000_0004)
        /// Permission to read extended attributes.
        public static let readExtendedAttributes = AccessMask(rawValue: 0x0000_0008)
        /// Permission to write extended attributes.
        public static let writeExtendedAttributes = AccessMask(rawValue: 0x0000_0010)
        /// Permission to execute a file or traverse a directory.
        public static let execute = AccessMask(rawValue: 0x0000_0020)
        /// Permission to delete child items from a directory.
        public static let deleteChild = AccessMask(rawValue: 0x0000_0040)
        /// Permission to read file or directory attributes.
        public static let readAttributes = AccessMask(rawValue: 0x0000_0080)
        /// Permission to write file or directory attributes.
        public static let writeAttributes = AccessMask(rawValue: 0x0000_0100)
        /// Permission to delete the item.
        public static let delete = AccessMask(rawValue: 0x0001_0000)
        /// Permission to read the security descriptor and ownership information.
        public static let readControl = AccessMask(rawValue: 0x0002_0000)
        /// Permission to modify the discretionary access-control list.
        public static let writeDACL = AccessMask(rawValue: 0x0004_0000)
        /// Permission to change the owner or group.
        public static let writeOwner = AccessMask(rawValue: 0x0008_0000)
        /// Permission to use the item for synchronization.
        public static let synchronize = AccessMask(rawValue: 0x0010_0000)
        /// Permission to access the system access-control list.
        public static let systemSecurity = AccessMask(rawValue: 0x0100_0000)
        /// Request the maximum permissions the server can grant.
        public static let maximumAllowed = AccessMask(rawValue: 0x0200_0000)
        /// Request all generic permissions.
        public static let genericAll = AccessMask(rawValue: 0x1000_0000)
        /// Request generic execution permissions.
        public static let genericExecute = AccessMask(rawValue: 0x2000_0000)
        /// Request generic write permissions.
        public static let genericWrite = AccessMask(rawValue: 0x4000_0000)
        /// Request generic read permissions.
        public static let genericRead = AccessMask(rawValue: 0x8000_0000)

        /// Creates an access mask from its SMB access bits.
        public init(rawValue: UInt32) {
            self.rawValue = rawValue
        }
    }

    /// An entry in a discretionary access-control list.
    public struct AccessControlEntry: Equatable, Hashable, Sendable {
        /// The effect of an access-control entry.
        ///
        /// Windows defines more kinds than the ones named here. An entry of another kind keeps its ``rawValue``, the
        /// type of the entry in [MS-DTYP] 2.4.4.1.
        public struct Kind: RawRepresentable, Equatable, Hashable, Sendable {
            /// The type of the entry, as the server sends it.
            public let rawValue: UInt8

            /// Grants the selected permissions.
            public static let allowed = Kind(rawValue: 0x00)
            /// Denies the selected permissions.
            public static let denied = Kind(rawValue: 0x01)
            /// Audits attempts to use the selected permissions.
            public static let systemAudit = Kind(rawValue: 0x02)
            /// Grants the selected permissions when the condition in ``AccessControlEntry/applicationData`` holds.
            public static let conditionallyAllowed = Kind(rawValue: 0x09)
            /// Denies the selected permissions when the condition in ``AccessControlEntry/applicationData`` holds.
            public static let conditionallyDenied = Kind(rawValue: 0x0A)

            /// Creates a kind from the type of an entry.
            public init(rawValue: UInt8) {
                self.rawValue = rawValue
            }
        }

        /// Inheritance and auditing behavior attached to an entry.
        public struct Flags: OptionSet, Equatable, Hashable, Sendable {
            /// The ACE flag bits sent to the server.
            public let rawValue: UInt8

            /// Child files inherit this entry.
            public static let objectInherit = Flags(rawValue: 0x01)
            /// Child directories inherit this entry.
            public static let containerInherit = Flags(rawValue: 0x02)
            /// Inheritance stops after the immediate child.
            public static let noPropagateInherit = Flags(rawValue: 0x04)
            /// The entry applies only to inherited children.
            public static let inheritOnly = Flags(rawValue: 0x08)
            /// The entry was inherited from a parent object.
            public static let inherited = Flags(rawValue: 0x10)
            /// Audit successful access attempts.
            public static let successfulAccess = Flags(rawValue: 0x40)
            /// Audit failed access attempts.
            public static let failedAccess = Flags(rawValue: 0x80)

            /// Creates ACE flags from their SMB flag bits.
            public init(rawValue: UInt8) {
                self.rawValue = rawValue
            }
        }

        /// Whether the entry allows, denies, or audits access.
        public let kind: Kind

        /// What an entry read from the server has between its mask and its trustee, which only entries about the
        /// objects of a directory service do. Kept so that the entry can be sent back.
        private let objectData: Data

        /// Inheritance and auditing flags.
        public let flags: Flags

        /// The permissions controlled by the entry.
        public let accessMask: AccessMask

        /// The user or group to which the entry applies.
        public let trustee: SID

        /// The data that follows the trustee, such as the condition of a ``Kind/conditionallyAllowed`` entry. Empty for
        /// the other kinds named in ``Kind``.
        public let applicationData: Data

        /// Creates an access-control entry.
        public init(
            kind: Kind,
            flags: Flags = [],
            accessMask: AccessMask,
            trustee: SID,
            applicationData: Data = Data()
        ) {
            self.kind = kind
            self.flags = flags
            self.accessMask = accessMask
            self.trustee = trustee
            self.applicationData = applicationData
            objectData = Data()
        }

        var bridgeValue: Bridge.AccessControlEntry {
            .init(
                kind: kind.rawValue,
                flags: flags.rawValue,
                accessMask: accessMask.rawValue,
                objectData: objectData,
                trustee: trustee.bridgeValue,
                applicationData: applicationData
            )
        }

        init(_ bridgeValue: Bridge.AccessControlEntry) {
            kind = Kind(rawValue: bridgeValue.kind)
            flags = Flags(rawValue: bridgeValue.flags)
            accessMask = AccessMask(rawValue: bridgeValue.accessMask)
            objectData = bridgeValue.objectData
            trustee = SID(bridgeValue.trustee)
            applicationData = bridgeValue.applicationData
        }
    }

    /// A discretionary access-control list (DACL).
    public struct AccessControlList: Equatable, Hashable, Sendable {
        /// The ACL wire-format revision.
        public enum Revision: UInt8, Equatable, Hashable, Sendable {
            /// The standard ACL revision used by basic ACE types.
            case standard = 0x02
            /// The directory-service ACL revision used by object-specific ACE types.
            case directoryService = 0x04
        }

        /// The ACL wire-format revision.
        public let revision: Revision

        /// The ordered access-control entries.
        public let entries: [AccessControlEntry]

        /// Whether the list is kept apart from the parent directory's: its inheritable entries don't reach this item.
        public let isProtected: Bool

        /// Whether the server put entries of the parent directory in the list, and updates them when the parent's
        /// change. Those are the entries flagged ``AccessControlEntry/Flags/inherited``.
        public let isAutoInherited: Bool

        /// Creates a discretionary access-control list.
        ///
        /// - Parameters:
        ///   - revision: The ACL wire-format revision.
        ///   - entries: The entries, in the order they are evaluated.
        ///   - isProtected: Whether to keep the parent directory's inheritable entries out.
        ///   - isAutoInherited: Whether the list has entries that the server keeps in step with the parent directory's.
        /// Pass on what a list that was read says.
        public init(
            revision: Revision = .standard,
            entries: [AccessControlEntry],
            isProtected: Bool = false,
            isAutoInherited: Bool = false
        ) {
            self.revision = revision
            self.entries = entries
            self.isProtected = isProtected
            self.isAutoInherited = isAutoInherited
        }

        var bridgeValue: Bridge.AccessControlList {
            .init(
                revision: revision.rawValue,
                entries: entries.map(\.bridgeValue),
                isProtected: isProtected,
                isAutoInherited: isAutoInherited
            )
        }

        init(_ bridgeValue: Bridge.AccessControlList) throws {
            guard let revision = Revision(rawValue: bridgeValue.revision) else {
                throw SMBError.ntStatus(
                    .invalidNetworkResponse,
                    posixCode: nil,
                    operation: "securityDescriptor",
                    message: "Server returned an access-control list of the unknown revision \(bridgeValue.revision)"
                )
            }
            self.init(
                revision: revision,
                entries: bridgeValue.entries.map(AccessControlEntry.init),
                isProtected: bridgeValue.isProtected,
                isAutoInherited: bridgeValue.isAutoInherited
            )
        }
    }

    /// The owner. Setting `nil` leaves the current owner unchanged.
    public let owner: SID?

    /// The primary group. Setting `nil` leaves the current group unchanged.
    public let group: SID?

    /// The DACL. An item read without one grants everyone full access, while an empty list grants nobody any. Setting
    /// `nil` leaves the current DACL unchanged.
    public let discretionaryAccessControlList: AccessControlList?

    /// Creates a descriptor with the security components to set.
    public init(
        owner: SID? = nil,
        group: SID? = nil,
        discretionaryAccessControlList: AccessControlList? = nil
    ) {
        self.owner = owner
        self.group = group
        self.discretionaryAccessControlList = discretionaryAccessControlList
    }

    var bridgeValue: Bridge.SecurityDescriptor {
        .init(
            owner: owner?.bridgeValue,
            group: group?.bridgeValue,
            discretionaryAccessControlList: discretionaryAccessControlList?.bridgeValue
        )
    }

    init(_ bridgeValue: Bridge.SecurityDescriptor) throws {
        owner = bridgeValue.owner.map(SID.init)
        group = bridgeValue.group.map(SID.init)
        discretionaryAccessControlList = try bridgeValue.discretionaryAccessControlList.map(AccessControlList.init)
    }
}
