#if canImport(Android)
    import Android
#endif
import Foundation

public extension SMBClient {
    /// Lists disk shares advertised by a server.
    ///
    /// The method connects to the server's `IPC$` share, enumerates shares through SRVSVC, filters the result to disk
    /// shares, and disconnects before returning. Cancelling the task interrupts it, also while it connects.
    ///
    /// - Parameters:
    ///   - server: The server to query.
    ///   - credentials: Optional credentials for authenticated enumeration.
    ///   - configuration: SMB negotiation and connection options.
    ///   - includeHidden: Whether to include shares marked as hidden.
    ///   - detail: How much information to request about each share. ``SMBShare/Detail/full`` adds each share's path,
    /// permissions and user counts, but Windows servers only return it to administrators and operators.
    /// - Returns: The server's visible disk shares.
    /// - Throws: `CancellationError` when the task is cancelled, or ``SMBError`` when context creation, authentication,
    /// connection, enumeration, or disconnection fails. A server that refuses ``SMBShare/Detail/full`` to the current
    /// user fails with ``SMBStatus/accessDenied``.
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
        // Without waiting: the task may have been cancelled during a name lookup, which nothing can interrupt.
        defer { Bridge.destroyContextInBackground(context: context) }

        return try await Bridge.listShares(
            context: context,
            server: server.address,
            user: credentials?.user,
            includeHidden: includeHidden,
            level: detail.bridgeValue,
            dialectRequirement: configuration.dialect.bridgeRequirement
        ).map(SMBShare.init)
    }

    /// Connects to a share.
    ///
    /// A client that exists is connected: the initializer negotiates, authenticates, and connects to `share` before it
    /// returns. The client closes itself when it is released; call ``close()`` when the moment matters.
    ///
    /// When the server's name has several addresses, the next one is tried as soon as the previous ones take more than
    /// a moment to answer, and the first to connect is used. Connecting has a deadline,
    /// ``SMBConfiguration/timeout``, and cancelling the task interrupts it.
    ///
    /// - Parameters:
    ///   - server: The server hosting the share.
    ///   - share: The share name to connect to.
    ///   - credentials: Optional credentials for the connection.
    ///   - configuration: SMB negotiation and transfer options.
    /// - Throws: `CancellationError` when the task is cancelled, or ``SMBError`` when the context cannot be created or
    /// the share connection fails.
    convenience init(
        _ server: SMBLocation,
        share: String,
        credentials: SMBCredentials? = nil,
        configuration: SMBConfiguration = SMBConfiguration()
    ) async throws {
        try await self.init(
            server,
            share: share,
            credentials: credentials,
            configuration: configuration,
            snapshot: nil
        )
    }

    /// Connects to a share as it is, or to one of its snapshots.
    internal convenience init(
        _ server: SMBLocation,
        share: String,
        credentials: SMBCredentials?,
        configuration: SMBConfiguration,
        snapshot: SMBSnapshot?
    ) async throws {
        try SMBPathValidation.validateShareName(share, operation: "SMBClient.init")

        let context = try await Self.makeConfiguredContext(
            configuration: configuration,
            credentials: credentials,
            server: server,
            snapshot: snapshot
        )

        let negotiatedDialect: SMBConfiguration.Dialect
        let serverGUID: UUID
        let sessionID: UInt64
        let maxReadSize: FileSize
        let maxWriteSize: FileSize
        do {
            try await Bridge.connectShare(
                context: context,
                server: server.address,
                share: share,
                user: credentials?.user,
                dialectRequirement: configuration.dialect.bridgeRequirement
            )
            let revision = try await Bridge.dialect(context: context)
            // libsmb2 only accepts a dialect that it offered, and it offers only these.
            guard let dialect = SMBConfiguration.Dialect(rawValue: revision.rawValue) else {
                throw SMBError.posix(
                    code: EPROTONOSUPPORT,
                    operation: "smb2_connect_share",
                    message: "The server negotiated \(revision), which SwiftSMB does not support"
                )
            }
            negotiatedDialect = dialect
            serverGUID = try await Bridge.serverGUID(context: context)
            sessionID = try await Bridge.sessionID(context: context)
            maxReadSize = try await FileSize(Bridge.maxReadSize(context: context))
            maxWriteSize = try await FileSize(Bridge.maxWriteSize(context: context))
        }
        catch {
            // Without waiting: the task may have been cancelled during a name lookup, which nothing can interrupt.
            Bridge.destroyContextInBackground(context: context)
            throw error
        }
        self.init(
            server: server,
            share: share,
            configuration: configuration,
            snapshot: snapshot,
            credentials: credentials,
            context: context,
            negotiatedDialect: negotiatedDialect,
            serverGUID: serverGUID,
            sessionID: sessionID,
            maxReadSize: maxReadSize,
            maxWriteSize: maxWriteSize
        )
    }

    /// Creates a context and applies negotiation options and credentials, destroying the context on failure.
    internal static func makeConfiguredContext(
        configuration: SMBConfiguration,
        credentials: SMBCredentials?,
        server: SMBLocation,
        snapshot: SMBSnapshot? = nil
    ) async throws -> Bridge.Context {
        try SMBPathValidation.validateCString(server.address, operation: "SMBClient.init")
        let context = try Bridge.createContext(snapshot: snapshot?.fileTime)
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
        let timeoutSeconds = SMBConfiguration.libsmb2TimeoutSeconds(for: configuration.timeout)
        if timeoutSeconds > 0 {
            try await Bridge.setTimeout(context: context, seconds: timeoutSeconds)
        }

        let bridgeDialect = configuration.dialect.bridgeValue
        if bridgeDialect != .any {
            try await Bridge.setDialect(context: context, dialect: bridgeDialect)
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

        if configuration.authentication != .automatic {
            try await Bridge.setAuthentication(context: context, method: configuration.authentication.bridgeValue)
        }
    }

    /// Applies authentication settings to a context before connection.
    internal static func configureCredentials(
        _ credentials: SMBCredentials?,
        server: SMBLocation,
        on context: Bridge.Context
    ) async throws {
        if let user = credentials?.user {
            try SMBPathValidation.validateCString(user, operation: "SMBClient.init")
            try await Bridge.setUser(context: context, user: user)
        }
        if let password = credentials?.password {
            try SMBPathValidation.validateCString(password, operation: "SMBClient.init")
            try await Bridge.setPassword(context: context, password: password)
        }
        if let domain = credentials?.domain ?? server.domain {
            try SMBPathValidation.validateCString(domain, operation: "SMBClient.init")
            try await Bridge.setDomain(context: context, domain: domain)
        }
        if let workstation = credentials?.workstation {
            try SMBPathValidation.validateCString(workstation, operation: "SMBClient.init")
            try await Bridge.setWorkstation(context: context, workstation: workstation)
        }
    }
}
