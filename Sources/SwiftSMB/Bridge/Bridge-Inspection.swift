import Foundation

// What the server can tell about an item that libsmb2 has no function for.

extension Bridge {
    /// Returns the rights the user has to an item, none if the server refuses to open it.
    ///
    /// The server works them out while opening the item to read its attributes, which conflicts with no other open of
    /// it and breaks no lease. Opening it with every right the server allows, and asking which ones it got, would.
    static func maximalAccess(context: Context, path: String) async throws -> AccessRights {
        do {
            return try await ask(context: context, requestCount: 2) { context in
                let compound = try Compound(
                    context: context,
                    operation: "accessRights",
                    opening: OpenRequest(
                        path: path,
                        access: .readAttributes,
                        contexts: [CreateContext(name: .maximalAccess)]
                    )
                )
                try compound.close()
                return (compound, { try AccessRights(maximalAccessIn: compound.opened.get()) })
            }
        }
        catch let error as SMBError where error.ntStatus == .accessDenied {
            return []
        }
    }

    /// Returns the path of an item as the server stores it, relative to the root of the share.
    static func normalizedPath(context: Context, path: String) async throws -> String {
        try await ask(context: context, requestCount: 3) { context in
            let compound = try Compound(
                context: context,
                operation: "canonicalPath",
                opening: OpenRequest(path: path, access: .readAttributes)
            )
            let name = try compound.query(.file(.normalizedName), maximumLength: 65536) { reply in
                try reply.path(at: 4, byteCount: reply.length(at: 0))
            }
            try compound.close()
            return (compound, { try String(name.get().drop { $0 == "/" }) })
        }
    }
}

extension Bridge.AccessRights {
    /// Decodes the answer to a ``Bridge/CreateContext/Name/maximalAccess`` context (MS-SMB2 2.2.14.2.5).
    init(maximalAccessIn reply: Bridge.OpenReply) throws {
        let operation = "accessRights"
        guard let data = reply.data(of: .maximalAccess) else {
            throw SMBError.fromStatus(.notSupported, operation: operation)
        }
        self = try data.withUnsafeBytes { buffer in
            let answer = Bridge.ReplyReader(buffer, operation: operation)
            let status = try SMBStatus(rawValue: answer.integer(at: 0))
            guard status == .success else { throw SMBError.fromStatus(status, operation: operation) }
            return try Self(rawValue: answer.integer(at: 4))
        }
    }
}
