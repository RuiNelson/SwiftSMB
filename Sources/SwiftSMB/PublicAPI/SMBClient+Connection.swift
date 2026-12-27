import Foundation

public extension SMBClient {
    /// Lists disk shares advertised by a server.
    ///
    /// The method connects to the server's `IPC$` share, enumerates shares through SRVSVC, filters the result to disk
    /// shares, and disconnects before returning.
    ///
    /// - Parameters:
    ///   - server: The server to query.
    ///   - credentials: Optional credentials for authenticated enumeration.
    ///   - configuration: SMB negotiation and connection options.
    ///   - includeHidden: Whether to include shares marked as hidden.
    ///   - detail: How much information to request about each share. ``SMBShare/Detail/full`` adds each share's path,
    /// permissions and user counts, but Windows servers only return it to administrators and operators.
    /// - Returns: The server's visible disk shares.
    /// - Throws: ``SMBError`` when context creation, authentication, connection, enumeration, or disconnection fails.
    /// A server that refuses ``SMBShare/Detail/full`` to the current user fails with ``SMBStatus/accessDenied``.
    static func listShares(
        _ server: SMBLocation,
        credentials: SMBCredentials? = nil,
        configuration: SMBConfiguration = SMBConfiguration(),
        includeHidden: Bool = false,
        detail: SMBShare.Detail = .standard
    ) async throws -> [SMBShare] {
        let context = try await makeConfiguredContext(
            configuration: configuration,
            credentials: credentials,
            server: server
        )
        defer { await Bridge.destroyContext(context: context) }

        return try await Bridge.listShares(
            context: context,
            server: server.address,
            user: credentials?.user,
            includeHidden: includeHidden,
            level: detail.bridgeValue
        ).map(SMBShare.init)
    }

    /// Connects to a share.
    ///
    /// A client that exists is connected: the initializer negotiates, authenticates, and connects to `share` before it
    /// returns. The client closes itself when it is released; call ``close()`` when the moment matters.
    ///
    /// - Parameters:
    ///   - server: The server hosting the share.
    ///   - share: The share name to connect to.
    ///   - credentials: Optional credentials for the connection.
    ///   - configuration: SMB negotiation and transfer options.
    /// - Throws: ``SMBError`` when the context cannot be created or the share connection fails.
    convenience init(
        _ server: SMBLocation,
        share: String,
        credentials: SMBCredentials? = nil,
        configuration: SMBConfiguration = SMBConfiguration()
    ) async throws {
        try SMBPathValidation.validateShareName(share, operation: .smb2ConnectShare)

        let context = try await Self.makeConfiguredContext(
            configuration: configuration,
            credentials: credentials,
            server: server
        )

        let maxReadSize: FileSize
        let maxWriteSize: FileSize
        do {
            try await Bridge.connectShare(
                context: context,
                server: server.address,
                share: share,
                user: credentials?.user
            )
            maxReadSize = try await FileSize(Bridge.maxReadSize(context: context))
            maxWriteSize = try await FileSize(Bridge.maxWriteSize(context: context))
        }
        catch {
            await Bridge.destroyContext(context: context)
            throw error
        }
        self.init(
            server: server,
            share: share,
            configuration: configuration,
            credentials: credentials,
            context: context,
            maxReadSize: maxReadSize,
            maxWriteSize: maxWriteSize
        )
    }

    /// Parses an SMB URL into its components.
    ///
    /// - Parameter string: An SMB URL, such as `smb://server/share/path`.
    /// - Returns: The parsed URL components.
    /// - Throws: ``SMBError`` if `string` is not a valid SMB URL.
    static func parseURL(_ string: String) throws -> SMBParsedURL {
        try SMBPathValidation.validateCString(string, operation: .smb2ParseURL)
        let parsedURL = try SMBParsedURL(Bridge.parseURL(string))
        try SMBPathValidation.validateShareName(parsedURL.share, operation: .smb2ParseURL)
        if let path = parsedURL.path {
            try SMBPathValidation.validatePath(path, operation: .smb2ParseURL, allowRoot: true, validation: .smb)
        }
        return parsedURL
    }

    /// Creates a context and applies negotiation options and credentials, destroying the context on failure.
    internal static func makeConfiguredContext(
        configuration: SMBConfiguration,
        credentials: SMBCredentials?,
        server: SMBLocation
    ) async throws -> Bridge.Context {
        try SMBPathValidation.validateCString(server.address, operation: .smb2ConnectShare)
        let context = try Bridge.createContext()
        do {
            try await configure(context, with: configuration)
            try await configureCredentials(credentials, server: server, on: context)
            return context
        }
        catch {
            await Bridge.destroyContext(context: context)
            throw error
        }
    }

    /// Applies negotiation options to a context before connection.
    internal static func configure(_ context: Bridge.Context, with configuration: SMBConfiguration) async throws {
        if let timeout = configuration.timeout {
            guard timeout >= 0, timeout <= Int(Int32.max) else {
                throw SMBError.invalidArgument(
                    cause: .timeoutMustFitInInt32Seconds,
                    onOperation: .smb2SetTimeout
                )
            }
            try await Bridge.setTimeout(context: context, seconds: timeout)
        }

        if let dialect = configuration.dialect {
            try await Bridge.setDialect(context: context, dialect: dialect.bridgeValue)
        }

        if let securityMode = configuration.securityMode {
            try await Bridge.setSecurityMode(context: context, mode: securityMode.bridgeValue)
        }

        switch configuration.encryption {
        case .automatic:
            break
        case .disabled:
            try await Bridge.setSeal(context: context, enabled: false)
        case .required:
            try await Bridge.setSeal(context: context, enabled: true)
        }

        switch configuration.signing {
        case .automatic:
            break
        case .disabled:
            try await Bridge.setSign(context: context, required: false)
        case .required:
            try await Bridge.setSign(context: context, required: true)
        }

        if let authentication = configuration.authentication {
            try await Bridge.setAuthentication(context: context, method: authentication.bridgeValue)
        }
    }

    /// Applies authentication settings to a context before connection.
    internal static func configureCredentials(
        _ credentials: SMBCredentials?,
        server: SMBLocation,
        on context: Bridge.Context
    ) async throws {
        if let user = credentials?.user {
            try SMBPathValidation.validateCString(user, operation: .smb2SetUser)
            try await Bridge.setUser(context: context, user: user)
        }
        if let password = credentials?.password {
            try SMBPathValidation.validateCString(password, operation: .smb2SetPassword)
            try await Bridge.setPassword(context: context, password: password)
        }
        if let domain = credentials?.domain ?? server.domain {
            try SMBPathValidation.validateCString(domain, operation: .smb2SetDomain)
            try await Bridge.setDomain(context: context, domain: domain)
        }
        if let workstation = credentials?.workstation {
            try SMBPathValidation.validateCString(workstation, operation: .smb2SetWorkstation)
            try await Bridge.setWorkstation(context: context, workstation: workstation)
        }
    }
}
