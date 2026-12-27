import Foundation

/// A Windows security identifier (SID).
public struct SMBSecurityIdentifier: Equatable, Hashable, CustomDebugStringConvertible, Sendable {
    /// The SID format revision.
    public let revision: UInt8

    /// The 48-bit identifier authority.
    public let identifierAuthority: UInt64

    /// The relative identifiers that form the rest of the SID.
    public let subauthorities: [UInt32]

    /// The well-known Everyone SID (`S-1-1-0`).
    public static let everyone = SMBSecurityIdentifier(identifierAuthority: 1, subauthorities: [0])

    /// Creates a security identifier.
    ///
    /// Validation of the 48-bit authority and the SMB maximum subauthority count occurs when the SID is sent.
    public init(revision: UInt8 = 1, identifierAuthority: UInt64, subauthorities: [UInt32]) {
        self.revision = revision
        self.identifierAuthority = identifierAuthority
        self.subauthorities = subauthorities
    }

    public var debugDescription: String {
        (["S", String(revision), String(identifierAuthority)] + subauthorities.map(String.init))
            .joined(separator: "-")
    }

    var bridgeValue: Bridge.SecurityIdentifier {
        .init(
            revision: revision,
            identifierAuthority: identifierAuthority,
            subauthorities: subauthorities
        )
    }
}

/// Access rights carried by an access-control entry.
public struct SMBAccessMask: OptionSet, Equatable, Hashable, CustomDebugStringConvertible, Sendable {
    /// The access-mask bits sent to the server.
    public let rawValue: UInt32

    /// Permission to read file data or list a directory.
    public static let readData = SMBAccessMask(rawValue: 0x0000_0001)
    /// Permission to write file data or create a file in a directory.
    public static let writeData = SMBAccessMask(rawValue: 0x0000_0002)
    /// Permission to append file data or create a subdirectory.
    public static let appendData = SMBAccessMask(rawValue: 0x0000_0004)
    /// Permission to read extended attributes.
    public static let readExtendedAttributes = SMBAccessMask(rawValue: 0x0000_0008)
    /// Permission to write extended attributes.
    public static let writeExtendedAttributes = SMBAccessMask(rawValue: 0x0000_0010)
    /// Permission to execute a file or traverse a directory.
    public static let execute = SMBAccessMask(rawValue: 0x0000_0020)
    /// Permission to delete child items from a directory.
    public static let deleteChild = SMBAccessMask(rawValue: 0x0000_0040)
    /// Permission to read file or directory attributes.
    public static let readAttributes = SMBAccessMask(rawValue: 0x0000_0080)
    /// Permission to write file or directory attributes.
    public static let writeAttributes = SMBAccessMask(rawValue: 0x0000_0100)
    /// Permission to delete the item.
    public static let delete = SMBAccessMask(rawValue: 0x0001_0000)
    /// Permission to read the security descriptor and ownership information.
    public static let readControl = SMBAccessMask(rawValue: 0x0002_0000)
    /// Permission to modify the discretionary access-control list.
    public static let writeDACL = SMBAccessMask(rawValue: 0x0004_0000)
    /// Permission to change the owner or group.
    public static let writeOwner = SMBAccessMask(rawValue: 0x0008_0000)
    /// Permission to use the item for synchronization.
    public static let synchronize = SMBAccessMask(rawValue: 0x0010_0000)
    /// Permission to access the system access-control list.
    public static let systemSecurity = SMBAccessMask(rawValue: 0x0100_0000)
    /// Request the maximum permissions the server can grant.
    public static let maximumAllowed = SMBAccessMask(rawValue: 0x0200_0000)
    /// Request all generic permissions.
    public static let genericAll = SMBAccessMask(rawValue: 0x1000_0000)
    /// Request generic execution permissions.
    public static let genericExecute = SMBAccessMask(rawValue: 0x2000_0000)
    /// Request generic write permissions.
    public static let genericWrite = SMBAccessMask(rawValue: 0x4000_0000)
    /// Request generic read permissions.
    public static let genericRead = SMBAccessMask(rawValue: 0x8000_0000)

    /// Creates an access mask from its SMB access bits.
    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public var debugDescription: String {
        "SMBAccessMask(rawValue: \(hex(rawValue)))"
    }
}

/// An entry in a discretionary access-control list.
public struct SMBAccessControlEntry: Equatable, Hashable, CustomDebugStringConvertible, Sendable {
    /// The effect of an access-control entry.
    public enum Kind: UInt8, Equatable, Hashable, Sendable {
        /// Grants the selected permissions.
        case allowed = 0x00
        /// Denies the selected permissions.
        case denied = 0x01
        /// Audits attempts to use the selected permissions.
        case systemAudit = 0x02
    }

    /// Inheritance and auditing behavior attached to an entry.
    public struct Flags: OptionSet, Equatable, Hashable, CustomDebugStringConvertible, Sendable {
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

        public var debugDescription: String {
            "SMBAccessControlEntry.Flags(rawValue: \(hex(rawValue)))"
        }
    }

    /// Whether the entry allows, denies, or audits access.
    public let kind: Kind

    /// Inheritance and auditing flags.
    public let flags: Flags

    /// The permissions controlled by the entry.
    public let accessMask: SMBAccessMask

    /// The user or group to which the entry applies.
    public let trustee: SMBSecurityIdentifier

    /// Creates an access-control entry.
    public init(
        kind: Kind,
        flags: Flags = [],
        accessMask: SMBAccessMask,
        trustee: SMBSecurityIdentifier
    ) {
        self.kind = kind
        self.flags = flags
        self.accessMask = accessMask
        self.trustee = trustee
    }

    public var debugDescription: String {
        "SMBAccessControlEntry(kind: \(kind), flags: \(flags.debugDescription), accessMask: \(accessMask.debugDescription), trustee: \(trustee.debugDescription))"
    }

    var bridgeValue: Bridge.AccessControlEntry {
        .init(
            kind: kind.rawValue,
            flags: flags.rawValue,
            accessMask: accessMask.rawValue,
            trustee: trustee.bridgeValue
        )
    }
}

/// A discretionary access-control list (DACL).
public struct SMBAccessControlList: Equatable, Hashable, CustomDebugStringConvertible, Sendable {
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
    public let entries: [SMBAccessControlEntry]

    /// Creates a discretionary access-control list.
    public init(revision: Revision = .standard, entries: [SMBAccessControlEntry]) {
        self.revision = revision
        self.entries = entries
    }

    public var debugDescription: String {
        "SMBAccessControlList(revision: \(revision), entries: \(entries))"
    }

    var bridgeValue: Bridge.AccessControlList {
        .init(revision: revision.rawValue, entries: entries.map(\.bridgeValue))
    }
}

/// Owner, group, and discretionary access-control information for an SMB item.
public struct SMBSecurityDescriptor: Equatable, Hashable, CustomDebugStringConvertible, Sendable {
    /// The new owner, or `nil` to leave the current owner unchanged.
    public let owner: SMBSecurityIdentifier?

    /// The new primary group, or `nil` to leave the current group unchanged.
    public let group: SMBSecurityIdentifier?

    /// The new DACL, or `nil` to leave the current DACL unchanged.
    public let discretionaryAccessControlList: SMBAccessControlList?

    /// Creates a descriptor containing the security components to update.
    public init(
        owner: SMBSecurityIdentifier? = nil,
        group: SMBSecurityIdentifier? = nil,
        discretionaryAccessControlList: SMBAccessControlList? = nil
    ) {
        self.owner = owner
        self.group = group
        self.discretionaryAccessControlList = discretionaryAccessControlList
    }

    public var debugDescription: String {
        "SMBSecurityDescriptor(owner: \(String(describing: owner)), group: \(String(describing: group)), discretionaryAccessControlList: \(String(describing: discretionaryAccessControlList)))"
    }

    var bridgeValue: Bridge.SecurityDescriptor {
        .init(
            owner: owner?.bridgeValue,
            group: group?.bridgeValue,
            discretionaryAccessControlList: discretionaryAccessControlList?.bridgeValue
        )
    }
}
