import Foundation
import SMB2

/// Identifies an SMB server.
public struct SMBLocation: Codable, Hashable, Equatable, Sendable {
    /// The server host name or IP address.
    public var host: String

    /// The SMB port to use, or `nil` to let `libsmb2` use its default.
    public var port: Int?

    /// The authentication domain to use when credentials don't specify one.
    public var domain: String?

    /// Creates an SMB server identifier.
    ///
    /// - Parameters:
    ///   - host: The server host name or IP address.
    ///   - port: The SMB port to use. Pass `nil` to use the default.
    ///   - domain: The default authentication domain for this server.
    public init(host: String, port: Int? = nil, domain: String? = nil) {
        self.host = host
        self.port = port
        self.domain = domain
    }

    /// Host and port in the format expected by `libsmb2`.
    ///
    /// Bare IPv6 hosts are always bracketed: `libsmb2` splits the address at the first `:` after the host, so an
    /// unbracketed IPv6 address would be misparsed even when no port is set. A host with a single colon is treated
    /// as an embedded `host:port` and passed through unchanged.
    var address: String {
        let isBareIPv6 = !host.hasPrefix("[") && host.lazy.count(where: { $0 == ":" }) >= 2
        let bracketedHost = isBareIPv6 ? "[\(host)]" : host
        guard let port else { return bracketedHost }
        return "\(bracketedHost):\(port)"
    }
}

/// Credentials used to authenticate with an SMB server.
///
/// Printing or logging a value shows its password.
public struct SMBCredentials: Codable, Equatable, Hashable, Sendable {
    /// The user name to authenticate as.
    public var user: String?

    /// The password for `user`.
    public var password: String?

    /// The authentication domain.
    public var domain: String?

    /// The workstation name to report during authentication.
    public var workstation: String?

    /// Creates an SMB credentials value.
    ///
    /// - Parameters:
    ///   - user: The user name to authenticate as.
    ///   - password: The password for `user`.
    ///   - domain: The authentication domain.
    ///   - workstation: The workstation name to report during authentication.
    public init(
        user: String? = nil,
        password: String? = nil,
        domain: String? = nil,
        workstation: String? = nil
    ) {
        self.user = user
        self.password = password
        self.domain = domain
        self.workstation = workstation
    }
}

/// Connection options that affect SMB negotiation and transfer behaviour.
public struct SMBConfiguration: Codable, Equatable, Hashable, Sendable {
    /// A concrete SMB protocol dialect.
    ///
    /// ``SMBClient/negotiatedDialect`` reports the dialect agreed with the server using this type, and
    /// ``DialectPreference/atLeast(_:)`` and ``DialectPreference/exact(_:)`` take it to constrain negotiation.
    /// Unrecognized dialect revisions reported by future servers preserve their wire value in ``unknown(_:)``.
    public enum Dialect: Equatable, Hashable, Comparable, Codable, CustomStringConvertible, Sendable {
        /// SMB 2.0.2 (`0x0202`).
        case smb2_02

        /// SMB 2.1 (`0x0210`).
        case smb2_10

        /// SMB 3.0 (`0x0300`).
        case smb3_00

        /// SMB 3.0.2 (`0x0302`).
        case smb3_02

        /// SMB 3.1.1 (`0x0311`).
        case smb3_11

        /// An unrecognized SMB dialect revision reported by the server.
        case unknown(UInt16)

        /// All SMB dialects recognized by SwiftSMB and `libsmb2`, ordered from oldest to newest.
        public static let allKnown: [Dialect] = [
            .smb2_02,
            .smb2_10,
            .smb3_00,
            .smb3_02,
            .smb3_11,
        ]

        /// Creates a dialect from its raw SMB2/SMB3 wire revision value.
        public init(rawValue: UInt16) {
            switch rawValue {
            case 0x0202: self = .smb2_02
            case 0x0210: self = .smb2_10
            case 0x0300: self = .smb3_00
            case 0x0302: self = .smb3_02
            case 0x0311: self = .smb3_11
            default: self = .unknown(rawValue)
            }
        }

        /// The raw SMB2/SMB3 dialect revision, as reported on the wire.
        public var rawValue: UInt16 {
            switch self {
            case .smb2_02: 0x0202
            case .smb2_10: 0x0210
            case .smb3_00: 0x0300
            case .smb3_02: 0x0302
            case .smb3_11: 0x0311
            case let .unknown(rawValue): rawValue
            }
        }

        /// Whether this dialect is one of the dialects recognized by SwiftSMB and `libsmb2`.
        public var isKnown: Bool {
            if case .unknown = self {
                return false
            }
            return true
        }

        /// Whether this dialect is in the SMB 2.x family.
        public var isSMB2: Bool {
            (rawValue >> 8) == 0x02
        }

        /// Whether this dialect is in the SMB 3.x family.
        public var isSMB3: Bool {
            (rawValue >> 8) == 0x03
        }

        /// A human-readable name for the dialect, such as `"SMB 3.1.1"`.
        public var description: String {
            switch self {
            case .smb2_02: "SMB 2.0.2"
            case .smb2_10: "SMB 2.1"
            case .smb3_00: "SMB 3.0"
            case .smb3_02: "SMB 3.0.2"
            case .smb3_11: "SMB 3.1.1"
            case let .unknown(rawValue): "SMB 0x\(String(rawValue, radix: 16, uppercase: true))"
            }
        }

        public static func < (lhs: Dialect, rhs: Dialect) -> Bool {
            lhs.rawValue < rhs.rawValue
        }

        /// The bridge representation for this dialect.
        var bridgeValue: Bridge.DialectRevision {
            .init(rawValue: rawValue)
        }

        /// The canonical string token for known dialects, or `nil` for `.unknown(_)`.
        var knownCodingName: String? {
            switch self {
            case .smb2_02: "smb2_02"
            case .smb2_10: "smb2_10"
            case .smb3_00: "smb3_00"
            case .smb3_02: "smb3_02"
            case .smb3_11: "smb3_11"
            case .unknown: nil
            }
        }

        /// Parses a canonical known dialect string token.
        init?(knownCodingName: Substring) {
            switch knownCodingName {
            case "smb2_02": self = .smb2_02
            case "smb2_10": self = .smb2_10
            case "smb3_00": self = .smb3_00
            case "smb3_02": self = .smb3_02
            case "smb3_11": self = .smb3_11
            default: return nil
            }
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            if let known = Dialect(knownCodingName: value[...]) {
                self = known
                return
            }
            if value.hasPrefix("0x") || value.hasPrefix("0X"),
               let raw = UInt16(value.dropFirst(2), radix: 16) {
                self = Dialect(rawValue: raw)
                return
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported SMB dialect: \(value)"
            )
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            if let name = knownCodingName {
                try container.encode(name)
            }
            else {
                let hex = String(rawValue, radix: 16, uppercase: true)
                let padded = String(repeating: "0", count: max(0, 4 - hex.count)) + hex
                try container.encode("0x\(padded)")
            }
        }
    }

    /// SMB dialect negotiation preferences.
    public enum DialectPreference: Codable, Equatable, Hashable, CaseIterable, Sendable {
        /// Negotiate any supported SMB2 or SMB3 dialect.
        case anyDialect

        /// Negotiate the specified dialect or any newer supported dialect.
        ///
        /// Pass one of the known ``Dialect`` cases (such as ``Dialect/smb3_00``). Passing ``Dialect/unknown(_:)``
        /// stops the process when assigned to an ``SMBConfiguration``.
        ///
        /// Connecting to a server that only supports older dialects throws an ``SMBError`` whose
        /// ``SMBError/posixCode`` is `EPROTONOSUPPORT`.
        ///
        /// ``Dialect/smb3_00`` and ``Dialect/smb3_11`` are enforced directly in the SMB2 negotiate request.
        /// ``Dialect/smb2_10`` and ``Dialect/smb3_02`` negotiate within the enclosing family, so an older dialect is
        /// only refused after authenticating.
        case atLeast(Dialect)

        /// Require a specific SMB dialect.
        ///
        /// Connecting to a server that does not support it throws an ``SMBError`` whose ``SMBError/posixCode`` is
        /// `EPROTONOSUPPORT`.
        ///
        /// Pass one of the known ``Dialect`` cases (such as ``Dialect/smb3_11``). Passing ``Dialect/unknown(_:)``
        /// stops the process when assigned to an ``SMBConfiguration``.
        case exact(Dialect)

        /// All valid dialect preferences: ``anyDialect``, plus ``atLeast(_:)`` and ``exact(_:)`` for every dialect in
        /// ``Dialect/allKnown``.
        public static let allCases: [DialectPreference] = [
            .anyDialect,
        ] + Dialect.allKnown.map(DialectPreference.atLeast) + Dialect.allKnown.map(DialectPreference.exact)

        public init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            if value == "anyDialect" {
                self = .anyDialect
                return
            }
            if value.hasPrefix("atLeast:"), let dialect = Dialect(knownCodingName: value.dropFirst("atLeast:".count)) {
                self = .atLeast(dialect)
                return
            }
            if value.hasPrefix("exact:"), let dialect = Dialect(knownCodingName: value.dropFirst("exact:".count)) {
                self = .exact(dialect)
                return
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported SMB dialect preference: \(value)"
            )
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .anyDialect:
                try container.encode("anyDialect")
            case let .atLeast(dialect):
                guard let name = dialect.knownCodingName else {
                    throw EncodingError.invalidValue(
                        dialect,
                        EncodingError.Context(
                            codingPath: encoder.codingPath,
                            debugDescription: "Unsupported SMB dialect: \(dialect)"
                        )
                    )
                }
                try container.encode("atLeast:\(name)")
            case let .exact(dialect):
                guard let name = dialect.knownCodingName else {
                    throw EncodingError.invalidValue(
                        dialect,
                        EncodingError.Context(
                            codingPath: encoder.codingPath,
                            debugDescription: "Unsupported SMB dialect: \(dialect)"
                        )
                    )
                }
                try container.encode("exact:\(name)")
            }
        }

        /// The `libsmb2` dialect offer for this preference, or `nil` when carrying an unrecognized dialect.
        var bridgeValue: Bridge.DialectPreference? {
            switch self {
            case .anyDialect:
                .any
            case let .atLeast(dialect):
                switch dialect {
                case .smb2_02, .smb2_10: .any
                case .smb3_00, .smb3_02: .anySMB3
                case .smb3_11: .smb3_11
                case .unknown: nil
                }
            case let .exact(dialect):
                switch dialect {
                case .smb2_02: .smb2_02
                case .smb2_10: .smb2_10
                case .smb3_00: .smb3_00
                case .smb3_02: .smb3_02
                case .smb3_11: .smb3_11
                case .unknown: nil
                }
            }
        }

        /// What the negotiated dialect must satisfy, if anything.
        var bridgeRequirement: Bridge.DialectRequirement? {
            switch self {
            case .anyDialect: nil
            case let .atLeast(dialect): .atLeast(dialect.bridgeValue)
            case let .exact(dialect): .exact(dialect.bridgeValue)
            }
        }
    }

    /// Authentication mechanisms supported by `libsmb2`.
    public enum Authentication: Int, Codable, Equatable, Hashable, CaseIterable, Sendable {
        /// Let `libsmb2` choose the authentication mechanism.
        case automatic = 0

        /// Use NTLMSSP authentication.
        case ntlmssp = 1

        /// The bridge representation for this authentication method.
        var bridgeValue: Bridge.AuthenticationMethod {
            switch self {
            case .automatic: .automatic
            case .ntlmssp: .ntlmssp
            }
        }
    }

    /// How SMB encryption is negotiated with the server.
    public enum Encryption: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
        /// Advertise encryption support and use it when the server or share requires it.
        case automatic

        /// Do not advertise or use SMB encryption.
        ///
        /// Connections to servers or shares that require encryption fail when this value is selected.
        case disabled

        /// Require SMB encryption and fail the connection when it cannot be negotiated.
        case required
    }

    /// How SMB signing is negotiated with the server.
    public enum Signing: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
        /// Sign messages when the server or share requires it, and otherwise leave the decision to `libsmb2`.
        case automatic

        /// Do not require signing.
        ///
        /// Connections to servers that require signing still sign their messages, because the server does not
        /// accept unsigned ones.
        case disabled

        /// Require SMB signing and fail the connection when it cannot be negotiated.
        case required
    }

    /// How strictly paths are checked before they are sent to the server.
    ///
    /// SMB does not tell the client which file system holds a share, and each one accepts different names: `CON` is
    /// a valid directory on a Mac or a Samba server, but not on NTFS. The server always has the final word and
    /// returns its own error for a name its file system rejects. A stricter level only rejects such names locally,
    /// before any request is sent.
    public enum PathValidation: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
        /// Only the rules of the SMB protocol ([MS-FSCC] 2.1.5): each component is 1 to 255 UTF-16 code units long,
        /// has no control characters (U+0000–U+001F) and none of `" \ / : | < > * ?`, and is not `..`; the whole
        /// path is at most 32,760 UTF-16 code units long.
        case smb

        /// The ``smb`` rules and those of NTFS: no component ends in a space or a period, and none is a reserved
        /// device name such as `CON`, `PRN`, `AUX`, `NUL`, `COM1` or `LPT1`, with or without an extension.
        case ntfsOverSMB

        /// The ``smb`` rules and those of Unix file systems such as ext4, APFS and ZFS: each component is at most
        /// 255 bytes long in UTF-8.
        case unixOverSMB
    }

    /// The command timeout, in seconds, or `nil` (or `.infinity`) to disable command timeouts.
    ///
    /// Positive finite values are rounded up to whole seconds for `libsmb2` (and clamped to `Int32.max`). Commands that
    /// exceed the timeout are aborted with an I/O timeout status. Establishing the connection always has a deadline:
    /// this value when finite, otherwise 30 seconds.
    ///
    /// Zero, negative, and NaN values stop the process with a precondition failure.
    public var timeout: TimeInterval? {
        didSet { Self.validateTimeout(timeout) }
    }

    /// The SMB dialect negotiation preference.
    ///
    /// Passing ``Dialect/unknown(_:)`` inside ``DialectPreference/atLeast(_:)`` or ``DialectPreference/exact(_:)``
    /// stops the process with a precondition failure.
    public var dialect: DialectPreference {
        didSet { Self.validateDialect(dialect) }
    }

    /// The SMB encryption negotiation policy.
    public var encryption: Encryption

    /// The SMB signing negotiation policy.
    public var signing: Signing

    /// The authentication mechanism to request.
    public var authentication: Authentication

    /// The preferred read/write block size, in bytes, or `nil` for the library default.
    ///
    /// Values larger than the connected server supports are clamped to ``SMBClient/maxReadSize`` and
    /// ``SMBClient/maxWriteSize``. A value of zero stops the process with a precondition failure.
    public var blockSize: FileSize? {
        didSet { Self.validateBlockSize(blockSize) }
    }

    /// How strictly paths are checked before they are sent to the server. The default is
    /// ``PathValidation/smb``.
    public var pathValidation: PathValidation

    /// Creates an SMB connection configuration.
    ///
    /// - Parameters:
    ///   - timeout: The command timeout, in seconds, or `nil`/`.infinity` for none. Zero, negative, and NaN values stop
    /// the process.
    ///   - dialect: The SMB dialect negotiation preference.
    ///   - encryption: The SMB encryption negotiation policy.
    ///   - signing: The SMB signing negotiation policy.
    ///   - authentication: The authentication mechanism to request.
    ///   - blockSize: The preferred read/write block size. Zero stops the process.
    ///   - pathValidation: How strictly paths are checked before they are sent to the server.
    public init(
        timeout: TimeInterval? = nil,
        dialect: DialectPreference = .anyDialect,
        encryption: Encryption = .automatic,
        signing: Signing = .automatic,
        authentication: Authentication = .automatic,
        blockSize: FileSize? = nil,
        pathValidation: PathValidation = .smb
    ) {
        Self.validateTimeout(timeout)
        Self.validateDialect(dialect)
        Self.validateBlockSize(blockSize)
        self.timeout = timeout
        self.dialect = dialect
        self.encryption = encryption
        self.signing = signing
        self.authentication = authentication
        self.blockSize = blockSize
        self.pathValidation = pathValidation
    }

    /// Decodes a configuration.
    ///
    /// An unknown ``pathValidation`` value, such as a level added by a later version, decodes as
    /// ``PathValidation/smb``: the server still checks every name, so the configuration stays usable.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedTimeout = try container.decodeIfPresent(TimeInterval.self, forKey: .timeout)
        if let decodedTimeout, !decodedTimeout.isInfinite {
            guard decodedTimeout.isFinite, decodedTimeout > 0 else {
                throw DecodingError.dataCorruptedError(
                    forKey: .timeout,
                    in: container,
                    debugDescription: "timeout must be positive or nil"
                )
            }
        }
        let decodedBlockSize = try container.decodeIfPresent(FileSize.self, forKey: .blockSize)
        if let decodedBlockSize, decodedBlockSize == 0 {
            throw DecodingError.dataCorruptedError(
                forKey: .blockSize,
                in: container,
                debugDescription: "blockSize must be greater than zero"
            )
        }
        timeout = decodedTimeout
        dialect = try container.decodeIfPresent(DialectPreference.self, forKey: .dialect) ?? .anyDialect
        encryption = try container.decodeIfPresent(Encryption.self, forKey: .encryption) ?? .automatic
        signing = try container.decodeIfPresent(Signing.self, forKey: .signing) ?? .automatic
        authentication = try container.decodeIfPresent(Authentication.self, forKey: .authentication) ?? .automatic
        blockSize = decodedBlockSize
        let pathValidation = try container.decodeIfPresent(String.self, forKey: .pathValidation)
        self.pathValidation = pathValidation.flatMap(PathValidation.init(rawValue:)) ?? .smb
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let timeout, timeout.isFinite {
            try container.encode(timeout, forKey: .timeout)
        }
        try container.encode(dialect, forKey: .dialect)
        try container.encode(encryption, forKey: .encryption)
        try container.encode(signing, forKey: .signing)
        try container.encode(authentication, forKey: .authentication)
        try container.encodeIfPresent(blockSize, forKey: .blockSize)
        try container.encode(pathValidation, forKey: .pathValidation)
    }

    private enum CodingKeys: String, CodingKey {
        case timeout
        case dialect
        case encryption
        case signing
        case authentication
        case blockSize
        case pathValidation
    }

    /// Validates a timeout value: `nil`, `.infinity`, or a positive finite value.
    static func validateTimeout(_ timeout: TimeInterval?) {
        guard let timeout else { return }
        precondition(
            timeout == .infinity || (timeout.isFinite && timeout > 0),
            "timeout must be positive, .infinity, or nil"
        )
    }

    /// Validates a dialect preference: `.atLeast(_)` and `.exact(_)` must carry a known dialect.
    static func validateDialect(_ dialect: DialectPreference) {
        precondition(
            dialect.bridgeValue != nil,
            "dialect must be .anyDialect, or .atLeast / .exact with a known SMBConfiguration.Dialect"
        )
    }

    /// Validates a block size: `nil` or greater than zero.
    static func validateBlockSize(_ blockSize: FileSize?) {
        guard let blockSize else { return }
        precondition(blockSize > 0, "blockSize must be greater than zero")
    }

    /// Converts a validated `TimeInterval?` timeout to whole `libsmb2` seconds (`0` for none).
    static func libsmb2TimeoutSeconds(for timeout: TimeInterval?) -> Int {
        guard let timeout, timeout.isFinite else { return 0 }
        let rounded = timeout.rounded(.up)
        if rounded >= Double(Int32.max) {
            return Int(Int32.max)
        }
        return max(1, Int(rounded))
    }
}

// MARK: - String conversion

/// Percent-escaping for the parts of a string form that sit before a delimiter (`;`, `:` and `/`).
private extension StringProtocol {
    /// Escapes `%`, `;`, `:` and `/` as `%XX`, so the part can be told apart from the delimiters around it.
    var delimiterEscaped: String {
        var result = ""
        for scalar in unicodeScalars {
            switch scalar {
            case "%": result += "%25"
            case ";": result += "%3B"
            case ":": result += "%3A"
            case "/": result += "%2F"
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// Reverses ``delimiterEscaped``; a `%` not followed by two hexadecimal digits stays as it is. `nil` when the
    /// escapes don't give valid UTF-8.
    var delimiterUnescaped: String? {
        let bytes = Array(utf8)
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            if bytes[index] == UInt8(ascii: "%"), index + 2 < bytes.count,
               let high = Self.hexValue(bytes[index + 1]), let low = Self.hexValue(bytes[index + 2]) {
                output.append(high << 4 | low)
                index += 3
            }
            else {
                output.append(bytes[index])
                index += 1
            }
        }
        // Decoding replaces invalid bytes, so the result only has the same bytes when all of them were valid.
        let decoded = String(decoding: output, as: UTF8.self)
        return decoded.utf8.elementsEqual(output) ? decoded : nil
    }

    private static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0") ... UInt8(ascii: "9"): byte - UInt8(ascii: "0")
        case UInt8(ascii: "a") ... UInt8(ascii: "f"): byte - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A") ... UInt8(ascii: "F"): byte - UInt8(ascii: "A") + 10
        default: nil
        }
    }
}

/// Validation of the IPv6 hosts of a string form.
private extension StringProtocol {
    /// Whether this is an IPv6 address, with or without a `%zone`, and without brackets.
    var isIPv6Host: Bool {
        let zone = drop { $0 != "%" }
        // A colon in the zone is a port that was added without brackets.
        guard zone.isEmpty || (zone.count > 1 && !zone.unicodeScalars.contains(":")) else { return false }
        return self[..<zone.startIndex].isIPv6Address
    }

    /// Whether this is an IPv6 address in one of the text forms of RFC 4291, section 2.2.
    private var isIPv6Address: Bool {
        guard !isEmpty, !hasPrefix(":") || hasPrefix("::"), !hasSuffix(":") || hasSuffix("::") else { return false }

        // A `::` leaves one empty part, or two when it starts or ends the address.
        var parts = split(separator: ":", omittingEmptySubsequences: false)[...]
        if hasPrefix("::") { parts.removeFirst() }
        if hasSuffix("::") { parts.removeLast() }
        let gaps = parts.count(where: \.isEmpty)

        var groups = parts.count - gaps
        // The last 32 bits can be written as an IPv4 address, which takes the place of two groups.
        if let last = parts.last, last.isIPv4Address {
            parts.removeLast()
            groups += 1
        }
        guard parts.allSatisfy({ $0.count <= 4 && $0.allSatisfy { $0.isASCII && $0.isHexDigit } }) else { return false }
        return gaps == 0 ? groups == 8 : gaps == 1 && groups < 8
    }

    /// Whether this is an IPv4 address in dotted decimal form.
    private var isIPv4Address: Bool {
        let parts = split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { part in
            let hasLeadingZero = part.count > 1 && part.first == "0"
            return !hasLeadingZero && part.allSatisfy { $0.isASCII && $0.isNumber } && UInt8(part) != nil
        }
    }
}

extension SMBLocation: LosslessStringConvertible, ExpressibleByStringLiteral {
    /// Creates a server from a string literal in `[domain;]host[:port]` form.
    ///
    /// A literal that does not parse as a valid location does not stop the process; the text becomes ``host``, and
    /// connecting reports the invalid address. For untrusted input from a user, pass a `String` value to
    /// ``init(_:)``, which returns `nil` when the string is malformed.
    public init(stringLiteral value: String) {
        self = SMBLocation(value) ?? SMBLocation(host: value)
    }

    /// Creates a server from its string form: `[domain;]host[:port]`, with an IPv6 host in brackets.
    ///
    /// ```swift
    /// let server = SMBLocation(serverField)
    /// ```
    ///
    /// The failable initializer takes a `String` value. Given a literal, `SMBLocation("…")` is read by Swift as the
    /// literal form, which never returns `nil`.
    ///
    /// The host is `host`, `[ipv6]`, or a bare IPv6 address (which has more than one colon and so cannot carry a port;
    /// bracket it to add one). The domain, when there is one, comes first and ends at the first `;`. In it
    /// `%`, `;`, `:` and `/` are written `%25`, `%3B`, `%3A` and `%2F`. A trailing `;` with nothing before it gives
    /// an empty domain, which is not the same as no domain.
    ///
    /// - Parameter string: The string to parse.
    /// - Returns: `nil` when the host is empty or contains white space, a control character or any of `;[]/\@`, when a
    /// host in brackets or with more than one colon is not an IPv6 address, when the port is not a number from 1 to
    /// 65535, or when the escapes in the domain don't give valid UTF-8.
    public init?(_ string: String) {
        // Delimiters are looked up as Unicode scalars: next to a combining mark, for example, they are only a part of a
        // `Character`.
        var domain: String?
        var address = string[...]
        if let semicolon = address.unicodeScalars.firstIndex(of: ";") {
            guard let unescaped = address[..<semicolon].delimiterUnescaped else { return nil }
            domain = unescaped
            address = address[address.unicodeScalars.index(after: semicolon)...]
        }

        guard !address.unicodeScalars.contains(where: { $0.properties.isWhitespace || $0 == ";" }) else { return nil }

        let host: Substring
        let portText: Substring?

        if address.hasPrefix("[") {
            guard let close = address.unicodeScalars.firstIndex(of: "]") else { return nil }
            host = address[address.index(after: address.startIndex) ..< close]
            // Anything else could hold a colon, which `address` would take for the start of a port.
            guard host.isIPv6Host else { return nil }
            let rest = address[address.unicodeScalars.index(after: close)...]
            if rest.isEmpty {
                portText = nil
            }
            else if rest.hasPrefix(":") {
                portText = rest.dropFirst()
            }
            else {
                return nil
            }
        }
        else if address.unicodeScalars.lazy.count(where: { $0 == ":" }) == 1,
                let colon = address.unicodeScalars.firstIndex(of: ":") {
            host = address[..<colon]
            portText = address[address.unicodeScalars.index(after: colon)...]
        }
        else {
            host = address
            portText = nil
            // Two or more colons: it can only be a bare IPv6 address.
            guard !host.unicodeScalars.contains(":") || host.isIPv6Host else { return nil }
        }

        guard !host.isEmpty, !host.unicodeScalars.contains(where: {
            "[]/\\@".unicodeScalars.contains($0) || $0.properties.generalCategory == .control
        }) else { return nil }

        var port: Int?
        if let portText {
            guard !portText.isEmpty, portText.allSatisfy(\.isASCII), portText.allSatisfy(\.isNumber),
                  let value = Int(portText), (1 ... 65535).contains(value) else { return nil }
            port = value
        }

        self.init(host: String(host), port: port, domain: domain)
    }

    /// The string form of the server: `[domain;]host[:port]`, with an IPv6 host in brackets.
    ///
    /// ``init(_:)`` reads it back into a server with the same domain and the same host and port. A ``host`` that was
    /// written with brackets, or with the port inside it, comes back in the plain form.
    ///
    /// This only holds for servers that ``init(_:)`` can describe. The string gives `nil`, or a different server, when
    /// ``host`` is not one that ``init(_:)`` accepts, when ``port`` is not from 1 to 65535, or when there is a port
    /// both in ``host`` and in ``port``.
    public var description: String {
        guard let domain else { return address }
        return "\(domain.delimiterEscaped);\(address)"
    }
}
