// The local listeners use POSIX sockets.
#if !os(Windows)
    @testable import SwiftSMB
    import Foundation
    import SMB2
    import Testing

    /// Lists of snapshots that do not fit the first reply, against a local listener that has as many as a test needs.
    @Suite("Snapshot lists", .serialized, .timeLimit(.minutes(1)))
    struct SnapshotListTests {
        /// How a server answers when the names do not fit.
        enum Style: CaseIterable {
            /// Without names (MS-SMB2 2.2.32.2).
            case noNames
            /// With the first names, and the length of all of them.
            case someNames
            /// The same, cut at the length asked for, with `STATUS_BUFFER_OVERFLOW`.
            case overflow
            /// With `STATUS_BUFFER_TOO_SMALL`, except to a request for 16 bytes.
            case samba
        }

        /// What a server answers to one request for the list.
        struct Turn {
            var count: Int
            var credits: UInt16 = 1
            var refusal: SMBStatus?
        }

        /// A server of snapshots. Every request takes the next of `turns`, and those after the last take it again.
        private final class Server: Sendable {
            let style: Style
            let turns: [Turn]
            /// The lengths asked for.
            let lengths = Protected<[Int]>([], label: "SwiftSMBTests.snapshotLengths")

            init(style: Style, turns: [Turn]) {
                self.style = style
                self.turns = turns
            }

            func reply(to command: UInt16, _ body: [UInt8]) -> LocalListener.Reply? {
                switch command {
                case UInt16(SMB2_CREATE.rawValue):
                    return .init(body: [89, 0] + [UInt8](repeating: 0, count: 86))
                case UInt16(SMB2_CLOSE.rawValue):
                    return .init(body: [60, 0] + [UInt8](repeating: 0, count: 58))
                case UInt16(SMB2_IOCTL.rawValue):
                    let length = body[44 ..< 48].reversed().reduce(0) { $0 << 8 | Int($1) }
                    let index = lengths.withLock { lengths in
                        lengths.append(length)
                        return lengths.count - 1
                    }
                    return list(turn: turns[min(index, turns.count - 1)], maximumLength: length)
                default:
                    return nil
                }
            }

            private func list(turn: Turn, maximumLength: Int) -> LocalListener.Reply {
                func failure(_ status: SMBStatus) -> LocalListener.Reply {
                    .init(status: status, credits: turn.credits, body: [9, 0, 0, 0, 0, 0, 0, 0, 0])
                }
                if let refusal = turn.refusal {
                    return failure(refusal)
                }
                var names = Data()
                for unit in (SnapshotListTests.names(turn.count).map { $0 + "\0" }.joined() + "\0").utf16 {
                    names.appendLittleEndian(unit)
                }
                let fits = Bridge.SnapshotList.headerLength + names.count <= maximumLength
                if !fits, style == .samba, maximumLength != 16 {
                    return failure(.bufferTooSmall)
                }
                let hasSomeNames = style == .someNames || style == .overflow
                let returned = fits ? turn.count : hasSomeNames ? (maximumLength - 12) / 50 : 0
                var output = Data()
                output.appendLittleEndian(UInt32(turn.count))
                output.appendLittleEndian(UInt32(returned))
                output.appendLittleEndian(UInt32(names.count))
                output += fits ? names : names.prefix(returned * 50)

                var body = Data([49, 0, 0, 0])
                body.appendLittleEndian(Bridge.ControlCode.enumerateSnapshots.rawValue)
                body += Data(count: 24)
                body.appendLittleEndian(UInt32(64 + 48))
                body.appendLittleEndian(UInt32(output.count))
                body += Data(count: 8)
                return .init(
                    status: !fits && style == .overflow ? .bufferOverflow : .success,
                    credits: turn.credits,
                    body: Array(body + output)
                )
            }
        }

        private static func names(_ count: Int) -> [String] {
            (0 ..< count).map { index in
                let fields = [index / 3600, index / 60 % 60, index % 60].map { ($0 < 10 ? "0" : "") + String($0) }
                return "@GMT-2026.01.02-" + fields.joined(separator: ".")
            }
        }

        /// Asks a server for its snapshots over a connection with `credits`, and returns what came of it and the
        /// lengths that were asked for.
        private static func list(
            style: Style = .noNames,
            turns: [Turn],
            credits: Int32 = 128,
            hasMultiCredit: Bool = true,
            maximumLength: Int = 65536
        ) async throws -> (names: Result<[String], any Error>, lengths: [Int]) {
            let listener = try #require(LocalListener())
            let client = try DroppedConnectionTests.makeClient(connectedTo: listener, timeout: 30)
            let context = try client.requireContext()
            await withCheckedContinuation { continuation in
                context.enqueue {
                    // What a negotiation would have set.
                    context.raw.pointee.dialect = UInt16(
                        (hasMultiCredit ? SMB2_VERSION_0302 : SMB2_VERSION_0202).rawValue
                    )
                    context.raw.pointee.supports_multi_credit = hasMultiCredit ? 1 : 0
                    context.raw.pointee.max_transact_size = 1 << 20
                    context.raw.pointee.max_read_size = 1 << 20
                    context.raw.pointee.max_write_size = 1 << 20
                    context.raw.pointee.credits = credits
                    continuation.resume()
                }
            }
            let server = Server(style: style, turns: turns)
            async let commands = listener.answerNextConnection(requests: .max) { server.reply(to: $0, $1) }
            let names: Result<[String], any Error>
            do {
                names = try await .success(Bridge.snapshotNames(context: context, maximumLength: maximumLength))
            }
            catch {
                names = .failure(error)
            }
            #expect(!client.closed)
            try await client.close()
            _ = await commands
            return (names, server.lengths.current)
        }

        private static func expectStatus(_ status: SMBStatus, of names: Result<[String], any Error>) {
            let error = #expect(throws: SMBError.self) { try names.get() }
            #expect(error?.ntStatus == status)
        }

        @Test("a list of more than 64 KiB comes whole, however the server says so", arguments: Style.allCases)
        func longList(style: Style) async throws {
            let (names, lengths) = try await Self.list(style: style, turns: [Turn(count: 1500)])
            #expect(try names.get() == Self.names(1500))
            #expect(lengths == [65536] + (style == .samba ? [16] : []) + [12 + 75002 + 1024])
        }

        @Test("a list that the credits do not pay for is asked for again once there are more")
        func momentarilyLowCredits() async throws {
            let (names, lengths) = try await Self.list(
                turns: [Turn(count: 1500), Turn(count: 1500, credits: 8)],
                credits: 3
            )
            #expect(try names.get() == Self.names(1500))
            #expect(lengths == [65536, 65536, 12 + 75002 + 1024])
        }

        @Test("a list that the connection cannot carry is an error", arguments: Style.allCases, [true, false])
        func tooLong(style: Style, hasMultiCredit: Bool) async throws {
            let (names, lengths) = try await Self.list(
                style: style,
                turns: [Turn(count: 1500)],
                credits: hasMultiCredit ? 3 : 128,
                hasMultiCredit: hasMultiCredit
            )
            Self.expectStatus(.bufferTooSmall, of: names)
            #expect(lengths.count(where: { $0 == 65536 }) == 4)
        }

        @Test("snapshots that come and go between the requests are no problem", arguments: Style.allCases)
        func changingList(style: Style) async throws {
            // More than there is room for, twice.
            let growing = style == .samba ? [5, 5, 100, 100, 100] : [5, 100, 100]
            let (names, _) = try await Self.list(
                style: style,
                turns: growing.map { Turn(count: $0) },
                maximumLength: 100
            )
            #expect(try names.get() == Self.names(100))

            let gone = try await Self.list(
                style: style,
                turns: [Turn(count: 5), Turn(count: 0)],
                maximumLength: 100
            )
            #expect(try gone.names.get().isEmpty)
        }

        @Test("a server that knows no snapshots has none, but one that knew of some has failed")
        func refusal() async throws {
            let refusal = Turn(count: 0, refusal: .notSupported)
            #expect(try await Self.list(turns: [refusal]).names.get().isEmpty)
            let (names, _) = try await Self.list(turns: [Turn(count: 1500), refusal])
            Self.expectStatus(.notSupported, of: names)
        }
    }
#endif
