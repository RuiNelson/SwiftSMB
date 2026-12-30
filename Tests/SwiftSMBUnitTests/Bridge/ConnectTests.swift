// The local listeners use POSIX sockets.
#if !os(Windows)
    @testable import SwiftSMB
    #if canImport(Android)
        import Android
    #endif
    import Foundation
    import SMB2
    import SMB2.Internal
    import Testing

    /// Connects against local listeners that never speak SMB, so no server is needed.
    @Suite("Connecting", .serialized, .timeLimit(.minutes(1)))
    struct ConnectTests {
        /// Far less than any connect deadline in these tests, and enough for a busy runner.
        private static let promptly = 3.0

        private static func elapsed(since start: DispatchTime) -> Double {
            Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000_000
        }

        /// Starts `operation`, cancels it after a moment, and checks that it ends at once with `CancellationError`.
        private static func expectPromptCancellation(
            _ operation: @escaping @Sendable () async throws -> Void
        ) async throws {
            let task = Task { try await operation() }
            try await Task.sleep(nanoseconds: 300_000_000)
            let start = DispatchTime.now()
            task.cancel()
            let result = await task.result
            #expect(elapsed(since: start) < promptly)
            #expect(throws: CancellationError.self) { try result.get() }
        }

        /// What an open client does not need a server for: a client around a context that is not connected.
        private static func makeUnconnectedClient(server: SMBLocation) throws -> SMBClient {
            try SMBClient(
                server: server,
                share: "share",
                configuration: SMBConfiguration(),
                credentials: nil,
                context: Bridge.createContext(),
                negotiatedDialect: .smb3_11,
                serverGUID: Foundation.UUID(),
                sessionID: 1,
                maxReadSize: 65536,
                maxWriteSize: 65536
            )
        }

        /// Measures the fastest of a few connects: a busy machine delays some of them, while a wait in the connect
        /// itself, if only for one interval of its loop, delays them all.
        @Test("a refused connection fails at once with ECONNREFUSED")
        func refusedConnection() async throws {
            var fastest = Double.infinity
            for _ in 0 ..< 5 {
                let port = try #require(LocalListener(isListening: false))
                let start = DispatchTime.now()
                let error = await #expect(throws: SMBError.self) {
                    _ = try await SMBClient(port.location, share: "share")
                }
                let elapsed = Self.elapsed(since: start)
                #expect(error?.posixCode == ECONNREFUSED)
                #expect(error?.operation == "smb2_connect_share")
                #expect(elapsed < Self.promptly)
                fastest = min(fastest, elapsed)
            }
            #expect(fastest < Double(Bridge.connectPollIntervalNanoseconds) / 1_000_000_000)
        }

        /// Without the protection this ends the test process, with SIGPIPE.
        @Test("writing to a connection that the server closed is an error, and not a signal")
        func writeAfterServerClosed() async throws {
            let listener = try #require(LocalListener())
            let context = try Bridge.createContext()
            defer { Bridge._destroyContext(context: context) }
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
            #expect(listener.resetNextConnection())
            try await Task.sleep(nanoseconds: 100_000_000)

            // Nothing was negotiated, so there are no credits to send with.
            context.raw.pointee.credits = 128
            #expect(smb2_echo_async(context.raw, { _, _, _, _ in }, nil) == 0)
            // The first write can still report the reset; the ones after it find the connection closed.
            for _ in 0 ..< 3 {
                #expect(smb2_write_to_socket(context.raw) == -1)
            }
            #expect(smb2_get_error(context.raw).map { String(cString: $0) }?.contains("closed") == true)
        }

        @Test("a name that does not resolve fails without a connection")
        func unresolvableName() async {
            let error = await #expect(throws: SMBError.self) {
                _ = try await SMBClient(SMBLocation(host: "no-such-host.invalid"), share: "share")
            }
            #expect(error?.operation == "smb2_connect_share")
        }

        @Test("the command timeout bounds a server that accepts and never answers")
        func timeoutWithMuteServer() async throws {
            let listener = try #require(LocalListener())
            let start = DispatchTime.now()
            let error = await #expect(throws: SMBError.self) {
                _ = try await SMBClient(
                    listener.location,
                    share: "share",
                    configuration: SMBConfiguration(timeout: 1)
                )
            }
            #expect(error?.ntStatus == .ioTimeout)
            #expect(Self.elapsed(since: start) >= 1)
            #expect(Self.elapsed(since: start) < 1 + Self.promptly)
        }

        @Test("the command timeout bounds an address that never answers")
        func timeoutWithSilentAddress() async throws {
            let listener = try #require(LocalListener())
            guard listener.fillBacklog() else { return }
            let start = DispatchTime.now()
            let error = await #expect(throws: SMBError.self) {
                _ = try await SMBClient(
                    listener.location,
                    share: "share",
                    configuration: SMBConfiguration(timeout: 1)
                )
            }
            // What smb2_connect_share reported, which callers tell from other failures by its message.
            #expect(error?.ntStatus == .shutdown)
            #expect(error?.message?.localizedCaseInsensitiveContains("timeout") == true)
            #expect(Self.elapsed(since: start) >= 1)
            #expect(Self.elapsed(since: start) < 1 + Self.promptly)
        }

        @Test("cancelling the task interrupts init, and closes its socket")
        func cancelInit() async throws {
            let listener = try #require(LocalListener())
            let location = listener.location
            try await Self.expectPromptCancellation {
                _ = try await SMBClient(location, share: "share")
            }
            #expect(await listener.peerClosesConnection(withinSeconds: Self.promptly))
        }

        @Test("cancelling the task interrupts init while no address answers")
        func cancelInitWithSilentAddress() async throws {
            let listener = try #require(LocalListener())
            guard listener.fillBacklog() else { return }
            let location = listener.location
            try await Self.expectPromptCancellation {
                _ = try await SMBClient(location, share: "share")
            }
        }

        @Test("cancelling the task interrupts listShares, and closes its socket")
        func cancelListShares() async throws {
            let listener = try #require(LocalListener())
            let location = listener.location
            try await Self.expectPromptCancellation {
                _ = try await SMBClient.listShares(location)
            }
            #expect(await listener.peerClosesConnection(withinSeconds: Self.promptly))
        }

        @Test("cancelling the task interrupts fork, and leaves the original client open")
        func cancelFork() async throws {
            let listener = try #require(LocalListener())
            let client = try Self.makeUnconnectedClient(server: listener.location)
            try await Self.expectPromptCancellation {
                _ = try await client.fork()
            }
            #expect(!client.closed)
            #expect(await listener.peerClosesConnection(withinSeconds: Self.promptly))
            try? await client.close()
        }

        @Test("a cancelled task does not connect")
        func alreadyCancelled() async throws {
            let listener = try #require(LocalListener())
            let location = listener.location
            let task = Task {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                _ = try await SMBClient(location, share: "share")
            }
            task.cancel()
            let result = await task.result
            #expect(throws: CancellationError.self) { try result.get() }
            #expect(!listener.hasPendingConnection(withinMilliseconds: 200))
        }

        /// Stands for a name lookup, which nothing can interrupt.
        @Test("cancelling does not wait for work that cannot be interrupted, and destroys the context after it")
        func cancelDuringUninterruptibleWork() async throws {
            let context = try Bridge.createContext()
            let start = DispatchTime.now()
            let task = Task {
                try await Bridge.performConnecting(context: context) { _ in
                    Thread.sleep(forTimeInterval: 1.5)
                }
            }
            try await Task.sleep(nanoseconds: 200_000_000)
            task.cancel()
            let result = await task.result
            #expect(Self.elapsed(since: start) < 1.4)
            #expect(throws: CancellationError.self) { try result.get() }

            Bridge.destroyContextInBackground(context: context)
            await Bridge.waitForPendingOperations(context: context)
            #expect(!context.isAlive)
        }

        @Test("destroying a context interrupts its connect")
        func destroyInterruptsConnect() async throws {
            let listener = try #require(LocalListener())
            let address = listener.location.address
            let context = try Bridge.createContext()
            let task = Task {
                try await Bridge.connectShare(context: context, server: address, share: "share")
            }
            try await Task.sleep(nanoseconds: 300_000_000)
            let start = DispatchTime.now()
            await Bridge.destroyContext(context: context)
            let result = await task.result
            #expect(Self.elapsed(since: start) < Self.promptly)
            #expect(throws: SMBError.connectionClosed) { try result.get() }
        }

        /// `localhost` has two addresses on most machines. The first one stays silent, and the second one accepts.
        @Test("an address that does not answer does not keep the next one from being tried")
        func triesNextAddress() async throws {
            let families = LocalListener.addressFamilies(ofHost: "localhost")
            guard families.count == 2,
                  let (silent, answering) = LocalListener.pair(families[0], families[1]),
                  silent.fillBacklog() else {
                return
            }
            let location = SMBLocation(host: "localhost", port: Int(silent.port))
            let start = DispatchTime.now()
            let task = Task { _ = try await SMBClient(location, share: "share") }
            #expect(answering.hasPendingConnection(withinMilliseconds: 3000))
            #expect(Self.elapsed(since: start) < Self.promptly)
            task.cancel()
            _ = await task.result
        }

        /// The first address refuses, so the second one is tried without waiting for anything.
        @Test("an address that refuses does not keep the next one from being tried")
        func triesNextAddressAfterRefusal() async throws {
            let families = LocalListener.addressFamilies(ofHost: "localhost")
            guard families.count == 2,
                  let (_, answering) = LocalListener.pair(families[0], families[1], isFirstListening: false) else {
                return
            }
            let location = SMBLocation(host: "localhost", port: Int(answering.port))
            let task = Task { _ = try await SMBClient(location, share: "share") }
            #expect(answering.hasPendingConnection(withinMilliseconds: 3000))
            task.cancel()
            _ = await task.result
        }

        /// The second address refuses while the first is still silent. That must not end the connect early.
        @Test("a refusal does not give up on an address that may still answer")
        func refusalKeepsPendingAddress() async throws {
            let families = LocalListener.addressFamilies(ofHost: "localhost")
            guard families.count == 2,
                  let (silent, _) = LocalListener.pair(families[0], families[1], isSecondListening: false),
                  silent.fillBacklog() else {
                return
            }
            let location = SMBLocation(host: "localhost", port: Int(silent.port))
            let start = DispatchTime.now()
            let error = await #expect(throws: SMBError.self) {
                _ = try await SMBClient(location, share: "share", configuration: SMBConfiguration(timeout: 2))
            }
            #expect(error?.ntStatus == .shutdown)
            #expect(Self.elapsed(since: start) >= 2)
        }

        @Test("dialect preferences offer only the matching dialects in NEGOTIATE")
        func dialectPreferencesOfferExpectedDialects() async throws {
            let cases: [(SMBConfiguration.DialectPreference, [UInt16])] = [
                (.any, [0x0202, 0x0210, 0x0300, 0x0302, 0x0311]),
                (.atLeast(.smb2_02), [0x0202, 0x0210, 0x0300, 0x0302, 0x0311]),
                (.atLeast(.smb2_10), [0x0210, 0x0300, 0x0302, 0x0311]),
                (.atLeast(.smb3_00), [0x0300, 0x0302, 0x0311]),
                (.atLeast(.smb3_02), [0x0302, 0x0311]),
                (.atLeast(.smb3_11), [0x0311]),
                (.exact(.smb2_02), [0x0202]),
                (.exact(.smb2_10), [0x0210]),
                (.exact(.smb3_00), [0x0300]),
                (.exact(.smb3_02), [0x0302]),
                (.exact(.smb3_11), [0x0311]),
            ]

            for (preference, expectedDialects) in cases {
                let listener = try #require(LocalListener())
                let context = try await SMBClient.makeConfiguredContext(
                    configuration: SMBConfiguration(dialect: preference),
                    credentials: nil,
                    server: listener.location
                )
                defer { Bridge._destroyContext(context: context) }

                #expect(
                    smb2_connect_share_async(
                        context.raw,
                        listener.location.address,
                        "share",
                        nil,
                        { _, _, _, _ in },
                        nil
                    ) == 0
                )
                for _ in 0 ..< 100 where context.raw.pointee.offered_dialect_count == 0 {
                    let events = try Bridge.waitForConnectionEvents(
                        context: context,
                        timeoutMilliseconds: 50,
                        failureMessage: "poll"
                    )
                    #expect(smb2_service(context.raw, events) == 0)
                }

                let count = Int(context.raw.pointee.offered_dialect_count)
                let offered = withUnsafeBytes(of: context.raw.pointee.offered_dialects) { buffer in
                    Array(buffer.bindMemory(to: UInt16.self).prefix(count))
                }
                #expect(offered == expectedDialects)
            }
        }
    }

    // MARK: - Local listeners

    /// A listening socket on a loopback address that accepts nothing by itself.
    final class LocalListener: @unchecked Sendable {
        let port: UInt16
        private let family: Int32
        private let socket: Int32
        private var fillers: [Int32] = []

        #if canImport(Glibc)
            private static let streamType = Int32(SOCK_STREAM.rawValue)
        #else
            private static let streamType = Int32(SOCK_STREAM)
        #endif

        /// - Parameters:
        ///   - port: The port to bind, or `0` for any that is free.
        ///   - isListening: Whether connections are accepted by the system. Otherwise the port is let go again, so they
        /// are refused: macOS ignores connections to a socket that is bound and does not listen.
        init?(family: Int32 = AF_INET, port: UInt16 = 0, isListening: Bool = true) {
            let descriptor = Self.makeSocket(family: family)
            guard descriptor >= 0 else { return nil }
            let isBound = Self.withLoopback(family: family, port: port) { bind(descriptor, $0, $1) } == 0
            guard isBound, !isListening || listen(descriptor, 1) == 0,
                  let boundPort = Self.boundPort(of: descriptor) else {
                Self.closeSocket(descriptor)
                return nil
            }
            if isListening {
                socket = descriptor
            }
            else {
                Self.closeSocket(descriptor)
                socket = -1
            }
            self.family = family
            self.port = boundPort
        }

        deinit {
            fillers.forEach(Self.closeSocket)
            Self.closeSocket(socket)
        }

        /// Two sockets on the same port, one for each family.
        static func pair(
            _ first: Int32,
            _ second: Int32,
            isFirstListening: Bool = true,
            isSecondListening: Bool = true
        ) -> (LocalListener, LocalListener)? {
            for _ in 0 ..< 20 {
                if let one = LocalListener(family: first, isListening: isFirstListening),
                   let other = LocalListener(family: second, port: one.port, isListening: isSecondListening) {
                    return (one, other)
                }
            }
            return nil
        }

        /// The families of a host's addresses, in the order they are tried.
        static func addressFamilies(ofHost host: String) -> [Int32] {
            var list: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(host, "445", nil, &list) == 0 else { return [] }
            defer { freeaddrinfo(list) }
            var families: [Int32] = []
            var next = list
            while let info = next {
                if !families.contains(info.pointee.ai_family) {
                    families.append(info.pointee.ai_family)
                }
                next = info.pointee.ai_next
            }
            return families
        }

        /// Accepts a connection and resets it at once. Returns whether there was one.
        func resetNextConnection() -> Bool {
            let connection = accept(socket, nil, nil)
            guard connection >= 0 else { return false }
            var lingering = linger(l_onoff: 1, l_linger: 0)
            setsockopt(connection, SOL_SOCKET, SO_LINGER, &lingering, socklen_t(MemoryLayout<linger>.size))
            Self.closeSocket(connection)
            return true
        }

        /// What a listener answers to a request, besides the header.
        struct Reply {
            var status: SMBStatus = .success
            var credits: UInt16 = 1
            var body: [UInt8]
        }

        /// Accepts a connection and answers its next `count` requests, each on its own also when they come in a
        /// compound. Then closes it. Returns the commands it answered.
        ///
        /// - Parameter reply: Answers a request, given its command and its body. By default, and where it returns
        /// `nil`, the commands whose reply has a structure of 4 bytes (echo, tree disconnect and logoff) succeed, and
        /// the others fail with `STATUS_OBJECT_NAME_NOT_FOUND`.
        func answerNextConnection(
            requests count: Int,
            reply: @escaping @Sendable (_ command: UInt16, _ body: [UInt8]) -> Reply? = { _, _ in nil }
        ) async -> [UInt16] {
            // Blocks, so it must not take a thread of the cooperative pool.
            await withCheckedContinuation { continuation in
                DispatchQueue.global()
                    .async { continuation.resume(returning: self.serveNextConnection(requests: count, reply: reply)) }
            }
        }

        private func serveNextConnection(
            requests count: Int,
            reply: (_ command: UInt16, _ body: [UInt8]) -> Reply?
        ) -> [UInt16] {
            let connection = accept(socket, nil, nil)
            guard connection >= 0 else { return [] }
            defer { Self.closeSocket(connection) }
            var commands: [UInt16] = []
            while commands.count < count {
                guard let prefix = Self.receive(4, from: connection) else { break }
                let length = Int(prefix[1]) << 16 | Int(prefix[2]) << 8 | Int(prefix[3])
                guard let frame = Self.receive(length, from: connection) else { break }
                var start = 0
                while start + 64 <= frame.count {
                    var header = Array(frame[start ..< start + 64])
                    let command = UInt16(header[12]) | UInt16(header[13]) << 8
                    let nextCommand = Int(header[20]) | Int(header[21]) << 8 | Int(header[22]) << 16
                    let isSuccess = [SMB2_ECHO, SMB2_TREE_DISCONNECT, SMB2_LOGOFF]
                        .contains { UInt16($0.rawValue) == command }
                    commands.append(command)
                    let end = nextCommand > 0 ? min(start + nextCommand, frame.count) : frame.count
                    let answer = reply(command, Array(frame[(start + 64) ..< max(end, start + 64)])) ?? (isSuccess
                        ? Reply(body: [4, 0, 0, 0])
                        : Reply(status: .objectNameNotFound, body: [9, 0, 0, 0, 0, 0, 0, 0, 0]))
                    header.replaceSubrange(8 ..< 12, with: withUnsafeBytes(
                        of: answer.status.rawValue.littleEndian,
                        Array.init
                    ))
                    header.replaceSubrange(14 ..< 16, with: withUnsafeBytes(
                        of: answer.credits.littleEndian,
                        Array.init
                    ))
                    header.replaceSubrange(16 ..< 20, with: [1, 0, 0, 0]) // SMB2_FLAGS_SERVER_TO_REDIR
                    header.replaceSubrange(20 ..< 24, with: [0, 0, 0, 0]) // Next command
                    let length = UInt32(header.count + answer.body.count)
                    let message = withUnsafeBytes(of: length.bigEndian, Array.init) + header + answer.body
                    guard send(connection, message, message.count, 0) == message.count else { return commands }
                    guard nextCommand > 0 else { break }
                    start += nextCommand
                }
            }
            return commands
        }

        private static func receive(_ count: Int, from connection: Int32) -> [UInt8]? {
            var bytes: [UInt8] = []
            var buffer = [UInt8](repeating: 0, count: 4096)
            while bytes.count < count {
                let received = recv(connection, &buffer, min(buffer.count, count - bytes.count), 0)
                guard received > 0 else { return nil }
                bytes += buffer[..<received]
            }
            return bytes
        }

        var location: SMBLocation {
            SMBLocation(host: family == AF_INET6 ? "::1" : "127.0.0.1", port: Int(port))
        }

        /// Fills the queue of connections nobody accepts, so that the address stops answering. Returns `false` where
        /// the system goes on accepting them, or refuses them.
        func fillBacklog() -> Bool {
            for _ in 0 ..< 64 {
                let descriptor = Self.makeSocket(family: family)
                guard descriptor >= 0 else { return false }
                fillers.append(descriptor)
                _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL, 0) | O_NONBLOCK)
                _ = Self.withLoopback(family: family, port: port) { connect(descriptor, $0, $1) }
                if Self.wait(for: descriptor, events: Int16(POLLOUT), milliseconds: 150) == 0 {
                    return true
                }
            }
            return false
        }

        func hasPendingConnection(withinMilliseconds milliseconds: Int32) -> Bool {
            Self.wait(for: socket, events: Int16(POLLIN), milliseconds: milliseconds) > 0
        }

        /// Accepts the pending connection and waits for its peer to close it.
        func peerClosesConnection(withinSeconds seconds: Double) async -> Bool {
            guard hasPendingConnection(withinMilliseconds: 1000) else { return false }
            let descriptor = accept(socket, nil, nil)
            guard descriptor >= 0 else { return false }
            defer { Self.closeSocket(descriptor) }
            let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(seconds * 1_000_000_000)
            var buffer = [UInt8](repeating: 0, count: 4096)
            while DispatchTime.now().uptimeNanoseconds < deadline {
                if Self.wait(for: descriptor, events: Int16(POLLIN), milliseconds: 0) > 0,
                   recv(descriptor, &buffer, buffer.count, 0) <= 0 {
                    return true
                }
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
            return false
        }

        private static func makeSocket(family: Int32) -> Int32 {
            #if canImport(Darwin)
                Darwin.socket(family, streamType, 0)
            #elseif canImport(Glibc)
                Glibc.socket(family, streamType, 0)
            #elseif canImport(Android)
                Android.socket(family, streamType, 0)
            #else
                -1
            #endif
        }

        private static func closeSocket(_ descriptor: Int32) {
            guard descriptor >= 0 else { return }
            close(descriptor)
        }

        private static func wait(for descriptor: Int32, events: Int16, milliseconds: Int32) -> Int32 {
            var descriptor = pollfd(fd: descriptor, events: events, revents: 0)
            return poll(&descriptor, 1, milliseconds)
        }

        private static func withLoopback(
            family: Int32,
            port: UInt16,
            _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32
        ) -> Int32 {
            if family == AF_INET6 {
                var address = sockaddr_in6()
                address.sin6_family = sa_family_t(AF_INET6)
                address.sin6_port = port.bigEndian
                address.sin6_addr = in6addr_loopback
                return withSocketAddress(address, body)
            }
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = port.bigEndian
            address.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
            return withSocketAddress(address, body)
        }

        private static func withSocketAddress(
            _ address: some Any,
            _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32
        ) -> Int32 {
            withUnsafeBytes(of: address) { bytes in
                body(bytes.baseAddress!.assumingMemoryBound(to: sockaddr.self), socklen_t(bytes.count))
            }
        }

        private static func boundPort(of descriptor: Int32) -> UInt16? {
            var storage = sockaddr_storage()
            var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
            return withUnsafeMutablePointer(to: &storage) { pointer -> UInt16? in
                let isKnown = pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    getsockname(descriptor, $0, &length)
                } == 0
                guard isKnown else { return nil }
                // The port is at the same offset for both families.
                return pointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    UInt16(bigEndian: $0.pointee.sin_port)
                }
            }
        }
    }
#endif
