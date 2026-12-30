// The local listeners use POSIX sockets.
#if !os(Windows)
    @testable import SwiftSMB
    #if canImport(Android)
        import Android
    #endif
    import Foundation
    import SMB2
    import Testing

    /// What a client does when its server goes away, against local listeners. Waiting for it would exceed the time
    /// limit.
    @Suite("Dropped connections", .serialized, .timeLimit(.minutes(1)))
    struct DroppedConnectionTests {
        /// A client with a TCP connection to `listener`, over which nothing was negotiated.
        private static func makeClient(connectedTo listener: LocalListener, timeout: Int32 = 0) throws -> SMBClient {
            let context = try Bridge.createContext()
            #expect(smb2_connect_async(context.raw, listener.location.address, { _, _, _, _ in }, nil) == 0)
            for _ in 0 ..< 100 where !context.hasConnectedSocket {
                let events = try Bridge.waitForConnectionEvents(
                    context: context,
                    timeoutMilliseconds: 50,
                    failureMessage: "poll"
                )
                #expect(smb2_service(context.raw, events) == 0)
            }
            try #require(context.hasConnectedSocket)
            // Without a negotiation there are no credits to send with.
            context.raw.pointee.credits = 128
            smb2_set_timeout(context.raw, timeout)
            return SMBClient(
                server: listener.location,
                share: "share",
                configuration: SMBConfiguration(),
                credentials: nil,
                context: context,
                negotiatedDialect: .smb3_11,
                serverGUID: Foundation.UUID(),
                sessionID: 1,
                maxReadSize: 65536,
                maxWriteSize: 65536
            )
        }

        /// The operations that must notice that the connection is gone.
        enum Operation: CaseIterable {
            case latency
            case hardLink
            case disconnectShare

            func run(on client: SMBClient, context: Bridge.Context) async throws {
                switch self {
                case .latency:
                    _ = try await client.latency
                case .hardLink:
                    try await client.createHardLink(path: "link", existingPath: "file")
                case .disconnectShare:
                    try await Bridge.disconnectShare(context: context)
                }
            }
        }

        @Test("an operation that finds the connection dropped closes the client", arguments: Operation.allCases)
        func droppedConnection(operation: Operation) async throws {
            let listener = try #require(LocalListener())
            let client = try Self.makeClient(connectedTo: listener)
            let context = try client.requireContext()
            #expect(listener.resetNextConnection())
            await #expect(throws: SMBError.self) { try await operation.run(on: client, context: context) }
            #expect(client.closed)
            try await client.close()
        }

        @Test("an operation without a socket fails and closes the client", arguments: [
            Operation.latency,
            .hardLink,
        ])
        func noSocket(operation: Operation) async throws {
            let listener = try #require(LocalListener())
            let client = try Self.makeClient(connectedTo: listener)
            let context = try client.requireContext()
            await Bridge.closeContext(context: context)
            #expect(!client.closed)
            await #expect(throws: SMBError.self) { try await operation.run(on: client, context: context) }
            #expect(client.closed)
        }

        @Test("an echo that is answered keeps the client open")
        func answeredEcho() async throws {
            let listener = try #require(LocalListener())
            let client = try Self.makeClient(connectedTo: listener)
            async let commands = listener.answerNextConnection(requests: 4)
            #expect(try await client.latency >= 0)
            #expect(!client.closed)
            #expect(try await client.latency >= 0)
            #expect(!client.closed)
            try await client.close()
            let expected = [SMB2_ECHO, SMB2_ECHO, SMB2_TREE_DISCONNECT, SMB2_LOGOFF].map { UInt16($0.rawValue) }
            #expect(await commands == expected)
        }

        @Test("an echo that is not answered in time fails with the command timeout, and keeps the client open")
        func unansweredEcho() async throws {
            let listener = try #require(LocalListener())
            let client = try Self.makeClient(connectedTo: listener, timeout: 1)
            let error = await #expect(throws: SMBError.self) { _ = try await client.latency }
            #expect(error?.ntStatus == .ioTimeout)
            #expect(error?.operation == "smb2_echo")
            #expect(!client.closed)
        }

        @Test(
            "a compound that times out before it is sent expires whole, and one that is partly sent stays whole",
            arguments: [false, true]
        )
        func timedOutCompound(isPartlySent: Bool) async throws {
            let listener = try #require(LocalListener())
            let client = try Self.makeClient(connectedTo: listener, timeout: 1)
            let context = try client.requireContext()
            // What the compound itself ends with, after its caller has given up.
            let outcome = Protected<any Error?>(nil, label: "SwiftSMBTests.timedOutCompound")
            let error = await #expect(throws: SMBError.self) {
                try await Bridge.performOverlapped(
                    context: context,
                    pduCount: 3,
                    isWithdrawable: false
                ) { (context, call: Bridge.OverlappedCall<Void>) in
                    let compound = try Bridge.Compound(
                        context: context,
                        operation: "compound",
                        opening: Bridge.OpenRequest(path: "file", access: .readAttributes)
                    )
                    _ = try compound.query(.file(.basic)) { _ in }
                    try compound.close()
                    // Without credits, libsmb2 leaves the compound in its queue.
                    context.raw.pointee.credits = 0
                    compound.send { error in
                        outcome.current = error
                        call.resolve(error.map { .failure($0) } ?? .success(()))
                    }
                    if isPartlySent {
                        // As if the socket had taken one byte: the first of the length, always 0 for one this short.
                        let head = try #require(context.raw.pointee.outqueue)
                        #expect(head.pointee.next_compound != nil)
                        #expect(send(smb2_get_fd(context.raw), [0] as [UInt8], 1, 0) == 1)
                        head.pointee.out.num_done = 1
                    }
                }
            }
            #expect(error?.ntStatus == .ioTimeout)
            #expect((outcome.current == nil) == isPartlySent)

            // The connection moves again. The echo waits for what is left of the compound.
            await withCheckedContinuation { continuation in
                context.enqueue {
                    context.raw.pointee.credits = 128
                    continuation.resume()
                }
            }
            let sent = (isPartlySent ? [SMB2_CREATE, SMB2_QUERY_INFO, SMB2_CLOSE] : []) +
                [SMB2_ECHO, SMB2_TREE_DISCONNECT, SMB2_LOGOFF]
            async let commands = listener.answerNextConnection(requests: sent.count)
            #expect(try await client.latency >= 0)
            let status = (outcome.current as? SMBError)?.ntStatus
            #expect(status == (isPartlySent ? .objectNameNotFound : .ioTimeout))
            #expect(!client.closed)
            try await client.close()
            #expect(await commands == sent.map { UInt16($0.rawValue) })
        }

        @Test("disconnecting leaves a context that can be used again, and disconnecting again fails")
        func disconnectKeepsContext() async throws {
            let listener = try #require(LocalListener())
            let client = try Self.makeClient(connectedTo: listener)
            let context = try client.requireContext()
            async let commands = listener.answerNextConnection(requests: 2)
            try await Bridge.disconnectShare(context: context)
            #expect(await commands == [UInt16(SMB2_TREE_DISCONNECT.rawValue), UInt16(SMB2_LOGOFF.rawValue)])
            #expect(context.isAlive)
            #expect(!context.hasConnectedSocket)

            await #expect(throws: SMBError.self) { try await Bridge.disconnectShare(context: context) }
            #expect(context.isAlive)
        }

        @Test("closing reports no error when the server answers, and may be repeated")
        func closeAnswered() async throws {
            let listener = try #require(LocalListener())
            let client = try Self.makeClient(connectedTo: listener)
            async let commands = listener.answerNextConnection(requests: 2)
            try await client.close()
            #expect(await commands.count == 2)
            #expect(client.closed)
            try await client.close()
        }

        @Test("closing destroys the context also when the server never answers", arguments: [true, false])
        func closeUnanswered(inBackground: Bool) async throws {
            let listener = try #require(LocalListener())
            var client: SMBClient? = try Self.makeClient(connectedTo: listener, timeout: 1)
            let context = try #require(try client?.requireContext())
            if inBackground {
                // `deinit` tears the connection down.
                client = nil
                await Bridge.waitForPendingOperations(context: context)
            }
            else {
                let error = await #expect(throws: SMBError.self) { try await client?.close() }
                #expect(error?.ntStatus == .ioTimeout)
            }
            #expect(!context.isAlive)
        }
    }
#endif
