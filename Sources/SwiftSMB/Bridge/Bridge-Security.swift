#if canImport(Android)
    import Android
#endif
import Foundation

// Security descriptors are encoded and decoded here instead of by libsmb2, whose structures lose what a descriptor
// needs to be read, changed and sent back: the flags that say how the list inherits, and the data of conditional
// entries.

extension Bridge {
    // MARK: - Types

    /// A security identifier (MS-DTYP 2.4.2).
    struct SecurityIdentifier: Equatable, Sendable {
        /// The most subauthorities an identifier has.
        static let maximumSubauthorityCount = 15

        let revision: UInt8
        let identifierAuthority: UInt64
        let subauthorities: [UInt32]
    }

    /// An access-control entry (MS-DTYP 2.4.4). Every type starts with an access mask, and has a trustee.
    struct AccessControlEntry: Equatable, Sendable {
        let kind: UInt8
        let flags: UInt8
        let accessMask: UInt32
        /// What an entry about the objects of a directory service has between the mask and the trustee.
        var objectData = Data()
        let trustee: SecurityIdentifier
        /// What follows the trustee, such as the condition of a conditional entry.
        var applicationData = Data()
    }

    /// A discretionary access-control list (MS-DTYP 2.4.5), with the flags of its descriptor that are about it.
    struct AccessControlList: Equatable, Sendable {
        let revision: UInt8
        let entries: [AccessControlEntry]
        var isProtected = false
        var isAutoInherited = false
    }

    /// The parts of a security descriptor (MS-DTYP 2.4.6) that SwiftSMB reads and sets.
    struct SecurityDescriptor: Equatable, Sendable {
        let owner: SecurityIdentifier?
        let group: SecurityIdentifier?
        let discretionaryAccessControlList: AccessControlList?
    }

    /// The control flags of a security descriptor (MS-DTYP 2.4.6).
    private struct SecurityDescriptorControl: OptionSet {
        let rawValue: UInt16

        static let hasDACL = SecurityDescriptorControl(rawValue: 0x0004)
        /// Asks the server to keep ``isDACLAutoInherited``, which it otherwise clears.
        static let requestsDACLAutoInheritance = SecurityDescriptorControl(rawValue: 0x0100)
        static let isDACLAutoInherited = SecurityDescriptorControl(rawValue: 0x0400)
        static let isDACLProtected = SecurityDescriptorControl(rawValue: 0x1000)
        /// The offsets in the descriptor count from its start.
        static let isSelfRelative = SecurityDescriptorControl(rawValue: 0x8000)
    }

    // MARK: - Reading and Setting

    /// Returns the owner, the group and the DACL of an item.
    static func securityDescriptor(context: Context, path: String) async throws -> SecurityDescriptor {
        try await ask(context: context, path: path, requestCount: 3) { context, path in
            let compound = try Compound(
                context: context,
                operation: "securityDescriptor",
                opening: OpenRequest(path: path, access: .readControl)
            )
            let descriptor = try compound.query(
                .security([.owner, .group, .discretionaryAccessControlList]),
                maximumLength: 65536,
                decode: SecurityDescriptor.init
            )
            try compound.close()
            return (compound, descriptor.get)
        }
    }

    /// Sets selected owner, group, and DACL fields on an SMB item.
    static func setSecurityDescriptor(
        context: Context,
        path: String,
        descriptor: SecurityDescriptor
    ) async throws {
        try validate(descriptor)

        var access: AccessRights = []
        var information: SecurityInformation = []
        if descriptor.owner != nil {
            access.insert(.writeOwner)
            information.insert(.owner)
        }
        if descriptor.group != nil {
            access.insert(.writeOwner)
            information.insert(.group)
        }
        if descriptor.discretionaryAccessControlList != nil {
            access.insert(.writeDACL)
            information.insert(.discretionaryAccessControlList)
        }

        try await perform(context: context) { [access, information] in
            try runFollowingLinks(path: path) { path in
                let compound = try Compound(
                    context: context,
                    operation: "setSecurityDescriptor",
                    opening: OpenRequest(path: path, access: access)
                )
                try compound.set(.security(information), to: descriptor.encoded())
                try compound.close()
                return (compound, {
                })
            }
        }
    }

    // MARK: - Validation

    private static let validationOperation = "SMBClient.setSecurityDescriptor"

    private static func validate(_ sid: SecurityIdentifier) throws {
        guard sid.identifierAuthority <= 0xFFFF_FFFF_FFFF else {
            throw SMBError.invalidArgument(.securityIdentifierAuthorityOutOfRange, operation: validationOperation)
        }
        guard sid.subauthorities.count <= SecurityIdentifier.maximumSubauthorityCount else {
            throw SMBError.invalidArgument(
                .securityIdentifierHasTooManySubauthorities(sid.subauthorities.count),
                operation: validationOperation
            )
        }
    }

    private static func validate(_ descriptor: SecurityDescriptor) throws {
        guard descriptor.owner != nil || descriptor.group != nil || descriptor.discretionaryAccessControlList != nil else {
            throw SMBError.invalidArgument(.securityDescriptorHasNoComponents, operation: validationOperation)
        }
        if let owner = descriptor.owner {
            try validate(owner)
        }
        if let group = descriptor.group {
            try validate(group)
        }
        if let list = descriptor.discretionaryAccessControlList {
            guard list.entries.count <= Int(UInt16.max) else {
                throw SMBError.invalidArgument(
                    .accessControlListHasTooManyEntries(list.entries.count),
                    operation: validationOperation
                )
            }
            for entry in list.entries {
                try validate(entry.trustee)
            }
            // The size of the list, and so that of each entry, is a 16-bit field too.
            guard list.encodedLength <= Int(UInt16.max) else {
                throw SMBError.posix(
                    code: POSIXErrorCode.EINVAL.rawValue,
                    operation: validationOperation,
                    message: "Access-control list exceeds the maximum SMB wire size"
                )
            }
        }
    }
}

// MARK: - Encoding

extension Bridge.SecurityIdentifier {
    var encodedLength: Int {
        8 + subauthorities.count * 4
    }

    fileprivate func encode(into data: inout Data) {
        data.append(revision)
        data.append(UInt8(subauthorities.count))
        // The authority is the only big-endian number of a descriptor.
        for shift in stride(from: 40, through: 0, by: -8) {
            data.append(UInt8(truncatingIfNeeded: identifierAuthority >> UInt64(shift)))
        }
        for subauthority in subauthorities {
            data.appendLittleEndian(subauthority)
        }
    }

    /// Decodes the identifier at `offset`.
    init(_ reply: Bridge.ReplyReader, at offset: Int) throws {
        revision = try reply.integer(at: offset)
        let count = try Int(reply.integer(at: offset + 1, as: UInt8.self))
        guard count <= Self.maximumSubauthorityCount else {
            throw reply.malformed("Server returned a security identifier with \(count) subauthorities")
        }
        identifierAuthority = try reply.bytes(at: offset + 2, count: 6).reduce(0) { $0 << 8 | UInt64($1) }
        subauthorities = try (0 ..< count).map { try reply.integer(at: offset + 8 + $0 * 4) }
    }
}

extension Bridge.AccessControlEntry {
    private static let headerLength = 8

    /// The length of the entry on the wire, which is a multiple of 4.
    var encodedLength: Int {
        (Self.headerLength + objectData.count + trustee.encodedLength + applicationData.count + 3) & ~3
    }

    fileprivate func encode(into data: inout Data) {
        let end = data.count + encodedLength
        data.append(kind)
        data.append(flags)
        data.appendLittleEndian(UInt16(encodedLength))
        data.appendLittleEndian(accessMask)
        data.append(objectData)
        trustee.encode(into: &data)
        data.append(applicationData)
        data.append(Data(count: end - data.count))
    }

    /// Decodes the entry at `offset`, which takes `length` bytes.
    fileprivate init(_ reply: Bridge.ReplyReader, at offset: Int, length: Int) throws {
        let entry = try Bridge.ReplyReader(reply.bytes(at: offset, count: length), operation: reply.operation)
        let kind = try entry.integer(at: 0, as: UInt8.self)
        let objectData = try Self.objectData(of: entry, kind: kind)
        let trusteeOffset = Self.headerLength + objectData.count
        let trustee = try Bridge.SecurityIdentifier(entry, at: trusteeOffset)
        let end = trusteeOffset + trustee.encodedLength
        try self.init(
            kind: kind,
            flags: entry.integer(at: 1),
            accessMask: entry.integer(at: 4),
            objectData: objectData,
            trustee: trustee,
            applicationData: Data(entry.bytes(at: end, count: entry.count - end))
        )
    }

    /// The flags and object types of an entry about the objects of a directory service (MS-DTYP 2.4.4.3), or nothing
    /// for any other kind.
    private static func objectData(of entry: Bridge.ReplyReader, kind: UInt8) throws -> Data {
        switch kind {
        case 0x05 ... 0x08, 0x0B, 0x0C, 0x0F, 0x10:
            let presence = try entry.integer(at: headerLength, as: UInt32.self) & 0x3
            return try Data(entry.bytes(at: headerLength, count: 4 + presence.nonzeroBitCount * 16))
        default:
            return Data()
        }
    }
}

extension Bridge.AccessControlList {
    private static let headerLength = 8

    var encodedLength: Int {
        entries.reduce(Self.headerLength) { $0 + $1.encodedLength }
    }

    fileprivate func encode(into data: inout Data) {
        data.append(revision)
        data.append(0)
        data.appendLittleEndian(UInt16(encodedLength))
        data.appendLittleEndian(UInt16(entries.count))
        data.appendLittleEndian(UInt16(0))
        for entry in entries {
            entry.encode(into: &data)
        }
    }

    /// Decodes the list at `offset`.
    fileprivate init(
        _ reply: Bridge.ReplyReader,
        at offset: Int,
        isProtected: Bool,
        isAutoInherited: Bool
    ) throws {
        let length = try Int(reply.integer(at: offset + 2, as: UInt16.self))
        let list = try Bridge.ReplyReader(reply.bytes(at: offset, count: length), operation: reply.operation)
        let count = try list.integer(at: 4, as: UInt16.self)
        var entries: [Bridge.AccessControlEntry] = []
        var position = Self.headerLength
        for _ in 0 ..< count {
            let length = try Int(list.integer(at: position + 2, as: UInt16.self))
            try entries.append(Bridge.AccessControlEntry(list, at: position, length: length))
            position += length
        }
        try self.init(
            revision: list.integer(at: 0),
            entries: entries,
            isProtected: isProtected,
            isAutoInherited: isAutoInherited
        )
    }
}

extension Bridge.SecurityDescriptor {
    /// The descriptor as the server takes it, with offsets from its start.
    func encoded() -> Data {
        var control: Bridge.SecurityDescriptorControl = .isSelfRelative
        if let list = discretionaryAccessControlList {
            control.insert(.hasDACL)
            if list.isProtected {
                control.insert(.isDACLProtected)
            }
            if list.isAutoInherited {
                control.formUnion([.isDACLAutoInherited, .requestsDACLAutoInheritance])
            }
        }

        let ownerOffset = 20
        let groupOffset = ownerOffset + (owner?.encodedLength ?? 0)
        let listOffset = groupOffset + (group?.encodedLength ?? 0)
        var data = Data([1, 0])
        data.appendLittleEndian(control.rawValue)
        data.appendLittleEndian(UInt32(owner == nil ? 0 : ownerOffset))
        data.appendLittleEndian(UInt32(group == nil ? 0 : groupOffset))
        data.appendLittleEndian(UInt32(0))
        data.appendLittleEndian(UInt32(discretionaryAccessControlList == nil ? 0 : listOffset))
        owner?.encode(into: &data)
        group?.encode(into: &data)
        discretionaryAccessControlList?.encode(into: &data)
        return data
    }

    /// Decodes a descriptor. A part whose offset is zero is missing.
    init(_ reply: Bridge.ReplyReader) throws {
        let control = try Bridge.SecurityDescriptorControl(rawValue: reply.integer(at: 2))
        func offset(at position: Int) throws -> Int? {
            let offset = try reply.length(at: position)
            return offset == 0 ? nil : offset
        }
        owner = try offset(at: 4).map { try Bridge.SecurityIdentifier(reply, at: $0) }
        group = try offset(at: 8).map { try Bridge.SecurityIdentifier(reply, at: $0) }
        discretionaryAccessControlList = try offset(at: 16).map {
            try Bridge.AccessControlList(
                reply,
                at: $0,
                isProtected: control.contains(.isDACLProtected),
                isAutoInherited: control.contains(.isDACLAutoInherited)
            )
        }
    }
}
