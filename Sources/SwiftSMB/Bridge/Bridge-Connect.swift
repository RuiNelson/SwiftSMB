#if canImport(Android)
    import Android
#endif
import Dispatch
import Foundation
import SMB2
import SMB2.Raw

// Connecting to a share. `smb2_connect_share` waits for one address at a time, and only moves on to the next one when
// the server refuses the connection, so a silent address (a filtered IPv6 one, for example) uses up the whole deadline.
// It cannot be interrupted either. This drives `smb2_connect_share_async` instead.

extension Bridge {
    // MARK: - Interruptible Connects

    /// The answer to a caller that waits for a connection, which cancelling its task gives early.
    private final class ConnectingCall<Value: Sendable>: Sendable {
        /// Tripped when the caller stops waiting.
        let signal = CancellationSignal()

        private enum Phase {
            case new
            case waiting(CheckedContinuation<Value, any Error>)
            case answered
        }

        private let phase = Protected<Phase>(.new, label: "com.ruinelson.SwiftSMB.bridge.connectingCall")

        /// Registers the caller. Returns `false`, having answered it, when its task is cancelled already.
        func begin(_ continuation: CheckedContinuation<Value, any Error>) -> Bool {
            let isAnswered = phase.withLock { phase in
                if case .answered = phase {
                    return true
                }
                phase = .waiting(continuation)
                return false
            }
            if isAnswered {
                continuation.resume(throwing: CancellationError())
            }
            return !isAnswered
        }

        /// Answers the caller. Returns `false` when it stopped waiting before.
        func answer(with result: Result<Value, any Error>) -> Bool {
            guard let continuation = takeContinuation() else { return false }
            continuation.resume(with: result)
            return true
        }

        /// Makes the caller stop waiting.
        func cancel() {
            signal.cancel()
            takeContinuation()?.resume(throwing: CancellationError())
        }

        private func takeContinuation() -> CheckedContinuation<Value, any Error>? {
            phase.withLock { phase in
                defer { phase = .answered }
                guard case let .waiting(continuation) = phase else { return nil }
                return continuation
            }
        }
    }

    /// Runs an operation that connects a context, on its queue, for a caller that stops waiting as soon as its task is
    /// cancelled.
    ///
    /// The caller gets `CancellationError` at once, even while the server's name is being looked up, which nothing can
    /// interrupt. `body` goes on until it sees that its signal is tripped, and the context, which nobody waits for any
    /// more, is then destroyed on its queue. Callers must not use a context after cancelling: they may only destroy it,
    /// with ``destroyContextInBackground(context:)`` so they don't wait for the lookup either.
    static func performConnecting<T: Sendable>(
        context: Context,
        _ body: @escaping @Sendable (CancellationSignal) throws -> T
    ) async throws -> T {
        let assertsOnMisuse = SMBMisuseScope.assertsOnMisuse
        let call = ConnectingCall<T>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard call.begin(continuation) else { return }
                context.enqueue {
                    guard context.isAlive else {
                        smbMisuseAssertion(.clientUsedAfterClosing, asserts: assertsOnMisuse)
                        _ = call.answer(with: .failure(SMBMisuseError.clientUsedAfterClosing))
                        return
                    }
                    let result = Result {
                        try settleWithdrawnRequests(context: context)
                        clearError(context: context)
                        return try body(call.signal)
                    }
                    if !call.answer(with: result) {
                        _destroyContext(context: context)
                    }
                }
            }
        } onCancel: {
            call.cancel()
        }
    }

    // MARK: - Connection

    /// The connection deadline, in seconds, used while connecting a context whose command timeout is `0`.
    static let defaultConnectTimeoutSeconds: Int32 = 30

    /// The longest a connecting loop waits before it checks whether it has been cancelled.
    private static let connectPollIntervalNanoseconds: UInt64 = 100_000_000

    private static let connectOperation = "smb2_connect_share"

    private final class ConnectState: PendingOperationState {
        var status: Int32 = SMB2_STATUS_SUCCESS
        var isFinished = false
    }

    private static let connectCallback: smb2_command_cb = { _, status, _, callbackData in
        guard let callbackData else { return }
        // libsmb2 reports some failures to connect with a positive errno.
        Unmanaged<ConnectState>.fromOpaque(callbackData).takeUnretainedValue().finish(status > 0 ? -status : status)
    }

    /// Connects to a share. With a `dialectRequirement`, a server that does not meet it always fails with the
    /// error of `unsupportedDialectError`, and the context is left disconnected.
    ///
    /// A connect that is cancelled, runs out of time, or loses its connection leaves commands unanswered, so the
    /// context is destroyed. When the server refuses the connection, the context can be used to connect again.
    ///
    /// - Parameter signal: Interrupts the connect when tripped, with `CancellationError`.
    static func _connectShare(
        context: Context,
        server: String,
        share: String,
        user: String? = nil,
        dialectRequirement: DialectRequirement? = nil,
        signal: CancellationSignal
    ) throws {
        // libsmb2 gives each command of the negotiation the context's timeout, and none when it is 0.
        let commandTimeout = context.commandTimeoutSeconds
        let connectTimeout = commandTimeout > 0 ? commandTimeout : defaultConnectTimeoutSeconds
        smb2_set_timeout(context.raw, connectTimeout)
        defer {
            if context.isAlive {
                smb2_set_timeout(context.raw, commandTimeout)
            }
        }

        do {
            try serviceConnect(
                context: context,
                server: server,
                share: share,
                user: user,
                timeoutSeconds: connectTimeout,
                signal: signal
            )
        }
        catch let failure as ConnectFailure {
            guard let error = failure.error as? SMBError else {
                throw failure.error
            }
            throw unsupportedDialectError(
                requirement: dialectRequirement,
                negotiated: failure.negotiated,
                connectError: error
            ) ?? error
        }
        if let error = unsupportedDialectError(
            requirement: dialectRequirement,
            negotiated: _dialect(context: context)
        ) {
            try? _disconnectShare(context: context)
            throw error
        }
    }

    /// Why a connect failed, with the dialect negotiated until then, which is gone when the context is destroyed.
    private struct ConnectFailure: Error {
        let error: any Error
        let negotiated: DialectRevision
    }

    /// Starts a connect and services the context until it finishes. Throws only ``ConnectFailure``.
    private static func serviceConnect(
        context: Context,
        server: String,
        share: String,
        user: String?,
        timeoutSeconds: Int32,
        signal: CancellationSignal
    ) throws {
        let state = ConnectState()
        let callbackData = Unmanaged.passRetained(state).toOpaque()
        defer { releaseWhenFinished(state, callbackData) }

        do {
            guard !signal.isCancelled else {
                state.isFinished = true
                throw CancellationError()
            }
            // Looks the server's name up before it returns.
            let status = server.withCString { serverPointer in
                share.withCString { sharePointer in
                    user.withOptionalCString { userPointer in
                        smb2_connect_share_async(
                            context.raw,
                            serverPointer,
                            sharePointer,
                            userPointer,
                            connectCallback,
                            callbackData
                        )
                    }
                }
            }
            if status == 0 {
                try serviceUntilConnected(
                    context: context,
                    state: state,
                    deadline: DispatchTime.now().uptimeNanoseconds + UInt64(timeoutSeconds) * 1_000_000_000,
                    signal: signal
                )
            }
            else {
                // The callback does not run when the connect could not start.
                state.finish(status > 0 ? -status : status)
            }
            try check(state.status, context: context, operation: connectOperation)
        }
        catch {
            let failure = ConnectFailure(error: error, negotiated: _dialect(context: context))
            if !state.isFinished {
                // The attempt still holds sockets, and commands that hold `state`. Destroying the context closes the
                // sockets and finishes `state`.
                _destroyContext(context: context)
            }
            else if !context.hasConnectedSocket {
                // libsmb2 keeps the sockets and addresses of a failed attempt, and the next connect would leak them.
                smb2_close_connecting_fds(context.raw)
            }
            throw failure
        }
    }

    /// Services the context until `state` finishes, trying the server's addresses as "Happy Eyeballs" does (RFC 8305):
    /// while an address does not answer, the next one is tried too, and the first to connect is used.
    ///
    /// The whole connect, from the TCP connection to the share, has a single monotonic `deadline`.
    private static func serviceUntilConnected(
        context: Context,
        state: ConnectState,
        deadline: UInt64,
        signal: CancellationSignal
    ) throws {
        // Attempts that failed while others were pending. libsmb2 ends the whole connect when it services a failed
        // attempt with no address left to try, so they are only serviced once no other attempt can succeed.
        var failedSockets: Set<t_socket> = []
        // libsmb2 keeps offering the addresses it could not even start connecting to.
        var isOutOfAddresses = false
        var nextAttemptAt: UInt64?

        func tryNextAddress() {
            nextAttemptAt = nil
            if smb2_service_fd(context.raw, noSocket, 0) < 0 {
                isOutOfAddresses = true
                context.clearErrorString()
            }
        }

        func service(_ socket: t_socket, events: Int32) throws {
            // The connect may have finished before the failure, or because of it. `state` then has the outcome.
            guard smb2_service_fd(context.raw, socket, events) < 0, !state.isFinished else { return }
            throw SMBError.fromBridge(
                context,
                operation: connectOperation,
                status: Int32(bitPattern: SMBStatus.shutdown.rawValue)
            )
        }

        while !state.isFinished {
            guard !signal.isCancelled else {
                throw CancellationError()
            }
            guard !context.isClosing else {
                throw SMBError.connectionClosed
            }
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline else {
                throw connectTimeoutError(context: context)
            }

            // Read again on every turn: servicing the context changes and reallocates libsmb2's array.
            var socketCount = 0
            var attemptIntervalMilliseconds: Int32 = -1
            let socketPointer = smb2_get_fds(context.raw, &socketCount, &attemptIntervalMilliseconds)
            let isConnected = context.hasConnectedSocket
            if isConnected {
                failedSockets.removeAll()
            }
            let sockets = Array(UnsafeBufferPointer(
                start: socketPointer,
                count: socketPointer == nil ? 0 : socketCount
            ))
            .filter { !failedSockets.contains($0) }
            guard !sockets.isEmpty else {
                throw noConnectionError(operation: connectOperation)
            }

            var wakeAt = min(deadline, now + connectPollIntervalNanoseconds)
            let hasNextAddress = !isConnected && !isOutOfAddresses && attemptIntervalMilliseconds >= 0
            if hasNextAddress {
                let attemptAt = nextAttemptAt ?? now + UInt64(attemptIntervalMilliseconds) * 1_000_000
                guard now < attemptAt else {
                    tryNextAddress()
                    continue
                }
                nextAttemptAt = attemptAt
                wakeAt = min(wakeAt, attemptAt)
            }

            let events = try waitForEvents(
                sockets: sockets,
                events: smb2_which_events(context.raw),
                timeoutMilliseconds: Int32((wakeAt - now + 999_999) / 1_000_000),
                failureMessage: "poll failed while connecting"
            )

            if isConnected {
                // Also without events, so that libsmb2 checks the timeouts of its commands.
                try service(sockets[0], events: events[0])
                continue
            }
            guard let index = events.firstIndex(where: { $0 != 0 }) else {
                continue
            }
            if isSocketFailure(events: events[index]), sockets.count > 1 {
                failedSockets.insert(sockets[index])
                if hasNextAddress {
                    tryNextAddress()
                }
            }
            else {
                // Either connected, or the last attempt failed: libsmb2 then tries the next address, or gives up.
                nextAttemptAt = nil
                try service(sockets[index], events: events[index])
            }
        }
    }

    /// The error of a connect that ran out of time: what `smb2_connect_share` reports while no address has answered,
    /// and what the unanswered command reports afterwards.
    private static func connectTimeoutError(context: Context) -> SMBError {
        context.hasConnectedSocket
            ? .ntStatus(
                .ioTimeout,
                posixCode: nil,
                operation: connectOperation,
                message: "The server did not answer in time"
            )
            : .ntStatus(
                .shutdown,
                posixCode: nil,
                operation: connectOperation,
                message: "Timeout expired and no connection exists"
            )
    }

    /// The `EPROTONOSUPPORT` error of a server that does not meet `requirement`, or `nil` when that is not the problem.
    ///
    /// Such a server shows itself in two ways: it refuses the negotiation with `STATUS_NOT_SUPPORTED`, because it
    /// supports none of the dialects offered, or it picks an unacceptable one of a wider offer. In the second case, the
    /// dialect is the problem to report even if the connection failed later for another reason (`connectError`).
    static func unsupportedDialectError(
        requirement: DialectRequirement?,
        negotiated: DialectRevision,
        connectError: SMBError? = nil
    ) -> SMBError? {
        guard let requirement else { return nil }
        let message: String
        if negotiated.rawValue == 0 {
            // Nothing was negotiated: a later STATUS_NOT_SUPPORTED (session or tree) comes with a dialect.
            guard connectError?.ntStatus == .notSupported else { return nil }
            message = "The server does not support \(requirement)"
        }
        else {
            guard !requirement.isMet(by: negotiated) else { return nil }
            message = "The server negotiated \(negotiated), but the configuration requires \(requirement)"
        }
        return .posix(
            code: POSIXErrorCode.EPROTONOSUPPORT.rawValue,
            operation: connectOperation,
            message: message
        )
    }

    /// Connects a context to a share on a server. Cancelling the task ends it as ``performConnecting(context:_:)``
    /// describes.
    static func connectShare(
        context: Context,
        server: String,
        share: String,
        user: String? = nil,
        dialectRequirement: DialectRequirement? = nil
    ) async throws {
        try await performConnecting(context: context) { signal in
            try _connectShare(
                context: context,
                server: server,
                share: share,
                user: user,
                dialectRequirement: dialectRequirement,
                signal: signal
            )
        }
    }
}
