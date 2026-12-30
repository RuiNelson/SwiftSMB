import Foundation

// Snapshots of a share: what it was at some moments, which the server kept. A context that reads one sends its time
// with every open (`Compound.open(_:)`).

extension Bridge {
    /// What the server says about its snapshots (MS-SMB2 2.2.32.2).
    struct SnapshotList: Equatable, Sendable {
        /// The length of the reply before the names.
        static let headerLength = 12

        /// What to ask for to learn only how long the names are, which every server has room to answer.
        static let minimumLength = 16

        /// How many snapshots there are, also when their names do not fit the reply.
        let count: Int
        /// The length of all the names, in bytes, also when they do not fit the reply.
        let namesLength: Int
        /// The names, such as `@GMT-2026.01.02-03.04.05`. None unless the reply has them all.
        let names: [String]
        /// Whether `names` are all there are.
        let isComplete: Bool

        init(_ reply: ReplyReader) throws {
            count = try reply.length(at: 0)
            namesLength = try reply.length(at: 8)
            // A server without room for all the names should send none, but may send the first ones.
            let hasAll = try !reply.isPartial && reply.length(at: 4) >= count
            // Each name ends with a NUL, and another one ends the list.
            names = try !hasAll || count == 0 ? [] : reply
                .string(at: Self.headerLength, byteCount: namesLength)
                .split(separator: "\0")
                .map(String.init)
            isComplete = hasAll && names.count >= count
        }
    }

    /// Returns the names of the snapshots of the share, none if the server keeps none.
    ///
    /// A list that does not fit the reply is asked for again, a few times: there can be new snapshots in the meantime,
    /// and the server can grant the credits that a longer reply takes. One that still does not fit is an error.
    ///
    /// - Parameter maximumLength: The most bytes to ask for at first, enough for some 1300 snapshots by default.
    static func snapshotNames(context: Context, maximumLength: Int = 65536) async throws -> [String] {
        let operation = "snapshots"
        var length = maximumLength
        for attempt in 0 ..< 4 {
            let list: SnapshotList
            do {
                list = try await snapshotList(
                    context: context,
                    operation: operation,
                    maximumLength: length,
                    isAlone: attempt > 0
                )
            }
            catch let error as SMBError {
                switch error.ntStatus {
                case .notSupported? where attempt == 0,
                     .invalidDeviceRequest? where attempt == 0,
                     .notImplemented? where attempt == 0:
                    return []
                case .bufferTooSmall?:
                    // Samba says no more than that, but tells the length when it is asked for the least.
                    list = try await snapshotList(
                        context: context,
                        operation: operation,
                        maximumLength: SnapshotList.minimumLength,
                        isAlone: true
                    )
                default:
                    throw error
                }
            }
            if list.isComplete {
                return list.names
            }
            // With room for snapshots taken in the meantime.
            length = SnapshotList.headerLength + list.namesLength + 1024
        }
        throw SMBError.fromStatus(.bufferTooSmall, operation: operation)
    }

    /// Asks once for the snapshots of the share, with a reply of up to `maximumLength` bytes, or as many as the
    /// credits pay for.
    ///
    /// - Parameter isAlone: Whether to wait until nothing else is under way, so that all the credits are for this.
    private static func snapshotList(
        context: Context,
        operation: String,
        maximumLength: Int,
        isAlone: Bool
    ) async throws -> SnapshotList {
        @Sendable func build(_ context: Context) throws -> (compound: Compound, answer: () throws -> SnapshotList) {
            let compound = try Compound(
                context: context,
                operation: operation,
                opening: OpenRequest(path: "", access: [.readData, .readAttributes])
            )
            let list = try compound.control(
                .enumerateSnapshots,
                // The open and the close take a credit each.
                maximumLength: min(
                    maximumLength,
                    context.maximumQueryLength(count: 1, credits: context.availableCredits - 2)
                ),
                acceptsPartialReply: true,
                decode: SnapshotList.init
            )
            try compound.close()
            return (compound, list.get)
        }

        guard isAlone else {
            return try await ask(context: context, requestCount: 3, byteCount: maximumLength, build: build)
        }
        return try await perform(context: context) {
            let (compound, answer) = try build(context)
            try compound.run()
            return try answer()
        }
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
