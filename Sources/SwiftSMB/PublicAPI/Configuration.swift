import SMB2

public extension SMB {
    /// Identifies an SMB server.
    struct Server: Codable, Hashable, Equatable, CustomDebugStringConvertible, Sendable {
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

        public var debugDescription: String {
            "SMB.Server(host: \(host), port: \(String(describing: port)), domain: \(String(describing: domain)))"
        }
    }

    /// Credentials used to authenticate with an SMB server.
    struct Credentials: Codable, CustomDebugStringConvertible, Equatable, Hashable, Sendable {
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

        public var debugDescription: String {
            "SMB.Credentials(user: \(user ?? "nil"), password: <redacted>, domain: \(domain ?? "nil"), workstation: \(workstation ?? "nil"))"
        }
    }

    /// Connection options that affect SMB negotiation and transfer behaviour.
    struct Configuration: Codable, CustomDebugStringConvertible, Equatable, Hashable, Sendable {
        /// How SMB encryption is negotiated with the server.
        public enum Encryption: String, Codable, Equatable, Hashable, Sendable {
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
        public enum Signing: String, Codable, Equatable, Hashable, Sendable {
            /// Sign messages when the server or share requires it, and otherwise leave the decision to libsmb2.
            case automatic

            /// Do not require signing.
            ///
            /// Connections to servers that require signing still sign their messages, because the server does not
            /// accept unsigned ones.
            case disabled

            /// Require SMB signing and fail the connection when it cannot be negotiated.
            case required
        }

        /// The command timeout, in seconds.
        ///
        /// Commands that exceed the timeout are aborted with an I/O timeout status. `nil` or `0` disables command
        /// timeouts. Establishing the connection always has a deadline: this value when it is positive, otherwise 30
        /// seconds.
        public var timeout: Int?

        /// The SMB dialect negotiation preference.
        public var dialect: Dialect?

        /// The SMB signing negotiation flags.
        public var securityMode: SecurityMode?

        /// The encoded form of ``encryption``: `nil`, `false`, and `true` stand for ``Encryption/automatic``,
        /// ``Encryption/disabled``, and ``Encryption/required``. It is kept, under the `requiresEncryption` key, so
        /// that configurations encoded by earlier versions still decode.
        private var encryptionRequirement: Bool?

        /// The SMB encryption negotiation policy.
        public var encryption: Encryption {
            get {
                switch encryptionRequirement {
                case nil: .automatic
                case false: .disabled
                case true: .required
                }
            }
            set {
                switch newValue {
                case .automatic:
                    encryptionRequirement = nil
                case .disabled:
                    encryptionRequirement = false
                case .required:
                    encryptionRequirement = true
                }
            }
        }

        /// The encoded form of ``signing``: `nil`, `false`, and `true` stand for ``Signing/automatic``,
        /// ``Signing/disabled``, and ``Signing/required``. It is kept, under the `requiresSigning` key, so that
        /// configurations encoded by earlier versions still decode.
        private var signingRequirement: Bool?

        /// The SMB signing negotiation policy.
        public var signing: Signing {
            get {
                switch signingRequirement {
                case nil: .automatic
                case false: .disabled
                case true: .required
                }
            }
            set {
                switch newValue {
                case .automatic:
                    signingRequirement = nil
                case .disabled:
                    signingRequirement = false
                case .required:
                    signingRequirement = true
                }
            }
        }

        /// Whether SMB signing is required.
        ///
        /// `nil`, `false`, and `true` stand for ``Signing/automatic``, ``Signing/disabled``, and
        /// ``Signing/required``.
        @available(*, deprecated, message: "Use signing, which has the same three states as encryption.")
        public var requiresSigning: Bool? {
            get { signingRequirement }
            set { signingRequirement = newValue }
        }

        /// The authentication mechanism to request.
        public var authentication: AuthenticationMethod?

        /// The preferred read/write block size.
        ///
        /// Values larger than the connected server supports are clamped by ``SMB/Connection/acceptedReadBlockSize(_:)``
        /// and ``SMB/Connection/acceptedWriteBlockSize(_:)``.
        public var transferBlockSize: Int?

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

        /// The encoded form of ``pathValidation``: `nil` stands for ``PathValidation/smb``, so that configurations
        /// encoded with the default level stay the same as those encoded by earlier versions.
        private var _pathValidation: PathValidation?

        /// How strictly paths are checked before they are sent to the server. The default is
        /// ``PathValidation/smb``.
        public var pathValidation: PathValidation {
            get {
                _pathValidation ?? .smb
            }
            set {
                _pathValidation = newValue == .smb ? nil : newValue
            }
        }

        /// Creates an SMB connection configuration.
        ///
        /// - Parameters:
        ///   - timeout: The command timeout, in seconds.
        ///   - dialect: The SMB dialect negotiation preference.
        ///   - securityMode: The SMB signing negotiation flags.
        ///   - encryption: The SMB encryption negotiation policy.
        ///   - signing: The SMB signing negotiation policy.
        ///   - authentication: The authentication mechanism to request.
        ///   - transferBlockSize: The preferred read/write block size.
        ///   - pathValidation: How strictly paths are checked before they are sent to the server.
        public init(
            timeout: Int? = nil,
            dialect: Dialect? = nil,
            securityMode: SecurityMode? = nil,
            encryption: Encryption = .automatic,
            signing: Signing = .automatic,
            authentication: AuthenticationMethod? = nil,
            transferBlockSize: Int? = nil,
            pathValidation: PathValidation = .smb
        ) {
            self.timeout = timeout
            self.dialect = dialect
            self.securityMode = securityMode
            self.encryption = encryption
            self.signing = signing
            self.authentication = authentication
            self.transferBlockSize = transferBlockSize
            self.pathValidation = pathValidation
        }

        /// Creates an SMB connection configuration with the signing requirement as a `Bool?`.
        ///
        /// - Parameters:
        ///   - timeout: The command timeout, in seconds.
        ///   - dialect: The SMB dialect negotiation preference.
        ///   - securityMode: The SMB signing negotiation flags.
        ///   - encryption: The SMB encryption negotiation policy.
        ///   - requiresSigning: Whether SMB signing is required.
        ///   - authentication: The authentication mechanism to request.
        ///   - transferBlockSize: The preferred read/write block size.
        ///   - pathValidation: How strictly paths are checked before they are sent to the server.
        @available(
            *,
            deprecated,
            message: "Use init(timeout:dialect:securityMode:encryption:signing:authentication:transferBlockSize:pathValidation:)."
        )
        public init(
            timeout: Int? = nil,
            dialect: Dialect? = nil,
            securityMode: SecurityMode? = nil,
            encryption: Encryption = .automatic,
            requiresSigning: Bool?,
            authentication: AuthenticationMethod? = nil,
            transferBlockSize: Int? = nil,
            pathValidation: PathValidation = .smb
        ) {
            self.init(
                timeout: timeout,
                dialect: dialect,
                securityMode: securityMode,
                encryption: encryption,
                signing: .automatic,
                authentication: authentication,
                transferBlockSize: transferBlockSize,
                pathValidation: pathValidation
            )
            signingRequirement = requiresSigning
        }

        /// Decodes a configuration.
        ///
        /// An unknown ``pathValidation`` value, such as a level added by a later version, decodes as
        /// ``PathValidation/smb``: the server still checks every name, so the configuration stays usable.
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            timeout = try container.decodeIfPresent(Int.self, forKey: .timeout)
            dialect = try container.decodeIfPresent(Dialect.self, forKey: .dialect)
            securityMode = try container.decodeIfPresent(SecurityMode.self, forKey: .securityMode)
            encryptionRequirement = try container.decodeIfPresent(Bool.self, forKey: .encryptionRequirement)
            signingRequirement = try container.decodeIfPresent(Bool.self, forKey: .signingRequirement)
            authentication = try container.decodeIfPresent(AuthenticationMethod.self, forKey: .authentication)
            transferBlockSize = try container.decodeIfPresent(Int.self, forKey: .transferBlockSize)
            let pathValidation = try container.decodeIfPresent(String.self, forKey: ._pathValidation)
            self.pathValidation = pathValidation.flatMap(PathValidation.init(rawValue:)) ?? .smb
        }

        public var debugDescription: String {
            "SMB.Configuration(timeout: \(String(describing: timeout)), dialect: \(String(describing: dialect)), securityMode: \(String(describing: securityMode)), encryption: \(encryption), signing: \(signing), authentication: \(String(describing: authentication)), transferBlockSize: \(String(describing: transferBlockSize)), pathValidation: \(pathValidation))"
        }

        private enum CodingKeys: String, CodingKey {
            case timeout
            case dialect
            case securityMode
            case encryptionRequirement = "requiresEncryption"
            case signingRequirement = "requiresSigning"
            case authentication
            case transferBlockSize
            case _pathValidation = "pathValidation"
        }
    }

    /// SMB dialect negotiation preferences.
    enum Dialect: Int, Codable, Equatable, Sendable {
        /// Negotiate any supported SMB2 or SMB3 dialect.
        case any = 0

        /// Negotiate any supported SMB2 dialect.
        case anySMB2 = 2

        /// Negotiate any supported SMB3 dialect.
        case anySMB3 = 3

        /// Require SMB 2.0.2.
        case smb2_02 = 202

        /// Require SMB 2.1.
        case smb2_10 = 210

        /// Require SMB 3.0.
        case smb3_00 = 300

        /// Require SMB 3.0.2.
        case smb3_02 = 302

        /// Require SMB 3.1.1.
        case smb3_11 = 311

        /// The bridge representation for this dialect.
        var bridgeValue: Bridge.DialectPreference {
            switch self {
            case .any: .any
            case .anySMB2: .anySMB2
            case .anySMB3: .anySMB3
            case .smb2_02: .smb2_02
            case .smb2_10: .smb2_10
            case .smb3_00: .smb3_00
            case .smb3_02: .smb3_02
            case .smb3_11: .smb3_11
            }
        }
    }

    /// Authentication mechanisms supported by `libsmb2`.
    enum AuthenticationMethod: Int, Codable, Equatable, Hashable, Sendable {
        /// Let `libsmb2` choose the authentication mechanism.
        case automatic = 0

        /// Use NTLMSSP authentication.
        case ntlmssp = 1

        /// Use Kerberos authentication.
        ///
        /// - Important: Kerberos does not work yet. SwiftSMB's libsmb2 build has no Kerberos support (it needs a GSSAPI
        /// library), so connecting with this method fails. Use ``ntlmssp`` or ``automatic`` instead. The case is kept
        /// so that the type and stored configurations stay stable until Kerberos is implemented.
        case kerberos = 2

        /// The bridge representation for this authentication method.
        var bridgeValue: Bridge.AuthenticationMethod {
            switch self {
            case .automatic:
                .automatic
            case .ntlmssp:
                .ntlmssp
            case .kerberos:
                .kerberos
            }
        }
    }

    /// SMB signing negotiation flags.
    struct SecurityMode: OptionSet, Equatable, Hashable, CustomDebugStringConvertible, Codable, Sendable {
        /// The raw SMB security mode bitfield.
        public let rawValue: UInt16

        /// Advertise that SMB signing is supported.
        public static let signingEnabled = SecurityMode(rawValue: Bridge.SecurityMode.signingEnabled.rawValue)

        /// Require SMB signing.
        public static let signingRequired = SecurityMode(rawValue: Bridge.SecurityMode.signingRequired.rawValue)

        /// Creates a security mode from a raw SMB bitfield.
        public init(rawValue: UInt16) {
            self.rawValue = rawValue
        }

        public var debugDescription: String {
            describeFlags([
                (.signingEnabled, "signingEnabled"),
                (.signingRequired, "signingRequired"),
            ], typeName: "SMB.SecurityMode")
        }

        /// The bridge representation for this security mode.
        var bridgeValue: Bridge.SecurityMode {
            .init(rawValue: rawValue)
        }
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

extension SMB.Server: CustomStringConvertible {
    /// Creates a server from its string form: `[domain;]host[:port]`, with an IPv6 host in brackets.
    ///
    /// ```swift
    /// let server = SMB.Server("192.168.1.1:4445")
    /// let corporate = SMB.Server("CORP;files.example.test")
    /// ```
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
