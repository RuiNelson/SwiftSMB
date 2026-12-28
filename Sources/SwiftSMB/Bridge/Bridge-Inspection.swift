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

extension Bridge {
    /// A stream of an item that is not the contents of a file.
    struct NamedStream: Equatable, Sendable {
        let name: String
        let size: FileSize
    }

    /// Returns the named streams of an item.
    static func namedStreams(context: Context, path: String) async throws -> [NamedStream] {
        try await ask(context: context, requestCount: 3) { context in
            let compound = try Compound(
                context: context,
                operation: "streams",
                opening: OpenRequest(path: path, access: .readAttributes)
            )
            let streams = try compound.query(.file(.stream), maximumLength: 65536, decode: NamedStream.decode)
            try compound.close()
            return (compound, streams.get)
        }
    }
}

extension Bridge.NamedStream {
    /// Decodes the streams of an item (MS-FSCC 2.4.49), leaving out the contents of a file, whose name is empty.
    static func decode(_ reply: Bridge.ReplyReader) throws -> [Self] {
        var streams: [Self] = []
        var offset = 0
        while offset < reply.count {
            // `:name:$DATA`, where the name can have any character but `:`.
            let fullName = try reply.string(at: offset + 24, byteCount: reply.length(at: offset + 4))
            let parts = fullName.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count >= 2, parts[0].isEmpty else {
                throw reply.malformed("Server returned a stream with an invalid name")
            }
            if !parts[1].isEmpty {
                try streams.append(Self(name: String(parts[1]), size: reply.integer(at: offset + 8)))
            }
            let nextOffset = try reply.length(at: offset)
            guard nextOffset > 0 else { break }
            offset += nextOffset
        }
        return streams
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
