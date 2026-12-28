import Foundation

// Snapshots of a share: what it was at some moments, which the server kept. A context that reads one sends its time
// with every open (`Compound.open(_:)`).

extension Bridge {
    /// What the server says about its snapshots (MS-SMB2 2.2.32.2).
    struct SnapshotList: Equatable, Sendable {
        /// The length of the reply before the names.
        static let headerLength = 12

        /// How many snapshots there are, also when their names do not fit the reply.
        let count: Int
        /// The length of all the names, in bytes.
        let namesLength: Int
        /// The names, such as `@GMT-2026.01.02-03.04.05`.
        let names: [String]

        init(_ reply: ReplyReader) throws {
            count = try reply.length(at: 0)
            namesLength = try reply.length(at: 8)
            // Each name ends with a NUL, and another one ends the list.
            names = try reply.integer(at: 4, as: UInt32.self) == 0 ? [] : reply
                .string(at: Self.headerLength, byteCount: namesLength)
                .split(separator: "\0")
                .map(String.init)
        }
    }

    /// Returns the names of the snapshots of the share, none if the server keeps none.
    ///
    /// - Parameter maximumLength: The most bytes to ask for at first, enough for some 1300 snapshots by default.
    static func snapshotNames(context: Context, maximumLength: Int = 65536) async throws -> [String] {
        func list(maximumLength: Int) async throws -> SnapshotList {
            try await ask(context: context, requestCount: 3, byteCount: maximumLength) { context in
                let compound = try Compound(
                    context: context,
                    operation: "snapshots",
                    opening: OpenRequest(path: "", access: [.readData, .readAttributes])
                )
                let list = try compound.control(
                    .enumerateSnapshots,
                    maximumLength: min(
                        maximumLength,
                        context.maximumQueryLength(count: 1, credits: context.availableCredits - 2)
                    ),
                    decode: SnapshotList.init
                )
                try compound.close()
                return (compound, list.get)
            }
        }

        let namesLength: Int
        do {
            let list = try await list(maximumLength: maximumLength)
            guard list.names.count < list.count else { return list.names }
            namesLength = list.namesLength
        }
        catch let error as SMBError {
            switch error.ntStatus {
            case .notSupported?, .invalidDeviceRequest?, .notImplemented?:
                return []
            case .bufferTooSmall?:
                // Samba says no more than that, but tells the length when it is asked for 16 bytes.
                namesLength = try await list(maximumLength: 16).namesLength
            default:
                throw error
            }
        }
        // With room for snapshots taken in the meantime.
        return try await list(maximumLength: SnapshotList.headerLength + namesLength + 1024).names
    }
}

extension Bridge.Context {
    /// Throws if the context reads a snapshot. Call it before anything that changes the share: libsmb2's own functions
    /// know nothing of snapshots, and would change the share as it is now.
    func requireWritable(operation: String) throws {
        guard snapshot == nil else {
            throw SMBError.invalidArgument(.snapshotCannotChange, operation: operation)
        }
    }
}

extension Bridge.CreateContext {
    /// Asks for the item as it was at `time`, which must be that of a snapshot (MS-SMB2 2.2.13.2.7).
    static func timeWarp(_ time: Bridge.FileTime) -> Self {
        var data = Data()
        data.appendLittleEndian(time.rawValue)
        return Self(name: .timeWarp, data: data)
    }
}

extension Bridge.OpenRequest {
    /// Whether nothing on the server changes through what this opens.
    var isReadOnly: Bool {
        disposition == .openExisting && access.isSubset(of: [
            .readData,
            .readExtendedAttributes,
            .readAttributes,
            .readControl,
            .synchronize,
        ])
    }
}
