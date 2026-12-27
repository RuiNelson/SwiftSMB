import Foundation

/// The connection's keep-alive: its task, and which start it belongs to.
struct SMBKeepAliveRegistry: Sendable {
    /// Increases on every start and stop, so a run can tell that it was stopped or replaced.
    var generation: UInt64 = 0
    var task: Task<Void, Never>?
}

/// The command timeout in force on a connection's context, and whether the keep-alive imposed it.
struct SMBCommandTimeout: Sendable, Equatable {
    /// In seconds. `0` disables command timeouts.
    var seconds: Int
    /// Whether ``seconds`` is the keep-alive's, given because the connection had no command timeout. An explicit
    /// ``SMBClient/stopKeepAlive()`` puts back `0`, unless the user set a timeout meanwhile.
    var imposedByKeepAlive = false

    /// The command timeout the user chose: ``seconds``, or `0` when the keep-alive imposed it.
    var chosenByUser: Int {
        imposedByKeepAlive ? 0 : seconds
    }

    /// Gives a connection with no command timeout, or with one an earlier keep-alive imposed, the keep-alive's deadline
    /// in whole seconds. A timeout the user chose is left alone.
    ///
    /// - Returns: Whether ``seconds`` changed.
    mutating func imposeForKeepAlive(timeout: TimeInterval) -> Bool {
        guard seconds == 0 || imposedByKeepAlive else { return false }
        let imposed = SMBKeepAliveEngine.imposedTimeoutSeconds(for: timeout)
        let changed = seconds != imposed
        seconds = imposed
        imposedByKeepAlive = true
        return changed
    }

    /// Puts back "no command timeout" when the keep-alive imposed the current one.
    ///
    /// - Returns: Whether ``seconds`` changed.
    mutating func restoreAfterKeepAlive() -> Bool {
        guard imposedByKeepAlive else { return false }
        imposedByKeepAlive = false
        let changed = seconds != 0
        seconds = 0
        return changed
    }

    /// A timeout set with ``SMBClient/timeout``, which the keep-alive never restores.
    mutating func setByUser(_ seconds: Int) {
        self.seconds = seconds
        imposedByKeepAlive = false
    }
}

/// Lets the keep-alive's task refer to its connection without keeping it alive.
private final class SMBWeakConnection: Sendable {
    weak let connection: SMBClient?

    init(_ connection: SMBClient) {
        self.connection = connection
    }
}

public extension SMBClient {
    /// A Boolean value indicating whether a keep-alive is running on this connection.
    ///
    /// It becomes `false` after ``stopKeepAlive()``, when the connection is disconnected or starts disconnecting
    /// gracefully, and after a problem that stops the keep-alive. In that last case it stays `true` while
    /// ``SMBKeepAlive/Configuration/onProblem`` runs, and becomes `false` once the callback returns, unless the
    /// callback started another keep-alive.
    var isKeepAliveRunning: Bool {
        protectedKeepAlive.withLock { $0.task != nil }
    }

    /// Starts sending SMB echo requests while the connection is idle, so that the server and the network between keep
    /// it open, and tells you when the connection stops answering.
    ///
    /// The keep-alive is quiet while the connection is used: every operation, from the moment it starts until it
    /// finishes, postpones the next echo, so a busy connection sends none. Starting counts as activity, so the first
    /// echo comes after a whole ``SMBKeepAlive/Configuration/interval``.
    ///
    /// ``SMBKeepAlive/Configuration/onProblem`` is called when the server answers slowly, which does not stop the
    /// keep-alive, and when it does not answer or the echo fails, after which the keep-alive stops. Calling this method
    /// while a keep-alive is running replaces it, so the previous configuration is no longer used: no callback of it
    /// starts after this method returns, although one that was already starting may still run.
    ///
    /// The keep-alive also stops with ``stopKeepAlive()``, ``close()``, ``closeGracefully()`` and when the
    /// connection is deallocated. It never keeps the connection alive by itself, but a callback that captures the
    /// connection strongly does until the keep-alive stops. It does not reconnect.
    ///
    /// - Important: On a connection with no command timeout, the keep-alive imposes one on every operation.
    ///
    /// If the connection has no command timeout (``SMBConfiguration/timeout`` is `nil` or `.infinity`, and ``timeout``
    /// was not set to a finite value), the keep-alive gives it one: ``SMBKeepAlive/Configuration/timeout`` rounded up
    /// to whole seconds (`libsmb2` counts whole seconds), so that an echo to a server that no longer answers cannot
    /// hold the connection, and a ``close()`` behind it, until the operating system gives up on the TCP connection.
    ///
    /// That timeout applies to every operation on the connection: a single request that takes longer, such as a large
    /// block on a slow link, fails with ``SMBStatus/ioTimeout``, and a blocking ``SMBFile/lock(_:nonBlocking:range:)``
    /// that used to wait indefinitely gives up with ``SMBStatus/ioTimeout`` once it expires (1 s with the default
    /// configuration). On slow connections, or to wait for locks, set a finite command timeout of your own before
    /// starting the keep-alive, or use non-blocking locks; the keep-alive leaves such a timeout alone. ``fork()`` does
    /// not inherit the imposed timeout: the new connection gets the one you chose.
    ///
    /// ``stopKeepAlive()`` restores no command timeout, unless ``timeout`` was set meanwhile, whose value then stays.
    /// The imposed timeout stays when a problem stops the keep-alive, because the connection is most likely broken and
    /// a ``close()`` must not wait for TCP to give up; call ``stopKeepAlive()``, set ``timeout``, or call
    /// ``startKeepAlive(_:)`` to change it then. Disconnecting does not restore it either, since the connection's
    /// context is destroyed.
    ///
    /// - Parameter configuration: How the keep-alive behaves and where it reports.
    /// - Throws: ``SMBMisuseError/clientUsedAfterClosing`` if the connection is closed, or is disconnecting gracefully.
    func startKeepAlive(_ configuration: SMBKeepAlive.Configuration) throws {
        let weakConnection = SMBWeakConnection(self)
        // Admission is checked under the keep-alive's lock, and disconnection closes admission before it stops the
        // keep-alive under that lock, so a keep-alive is never left running on a closed connection.
        let started = protectedKeepAlive.withLock { registry -> (Task<Void, Never>?, Bool)? in
            guard !closed, protectedOperations.withLock({ $0.phase == .accepting }) else {
                return nil
            }
            let previous = registry.task
            registry.generation += 1
            let generation = registry.generation
            let timeoutChanged = protectedCommandTimeout.withLock {
                $0.imposeForKeepAlive(timeout: configuration.timeout)
            }
            // Detached: it inherits neither the caller's task-local values nor its priority.
            registry.task = Task.detached(priority: .utility) {
                await SMBKeepAliveEngine.run(
                    configuration: configuration,
                    isCurrent: { weakConnection.connection?.isCurrentKeepAlive(generation) ?? false },
                    snapshot: { weakConnection.connection?.keepAliveSnapshot() },
                    sendEcho: {
                        guard let connection = weakConnection.connection else { return .stopped }
                        return await connection.sendKeepAliveEcho(configuredTimeout: configuration.timeout)
                    },
                    markActivity: { weakConnection.connection?.markActivity() }
                )
                weakConnection.connection?.finishKeepAlive(generation)
            }
            return (previous, timeoutChanged)
        }
        guard let (previous, timeoutChanged) = started else {
            try smbMisuse(.clientUsedAfterClosing)
        }
        previous?.cancel()
        if timeoutChanged {
            applyCommandTimeoutInBackground()
        }
    }

    /// Stops the keep-alive. Does nothing when none is running.
    ///
    /// The call does not wait for the keep-alive's task, nor for a callback that is running, so it may be made from
    /// ``SMBKeepAlive/Configuration/onProblem``, whose remaining work it does not cancel. No callback starts after it
    /// returns, although one that was already starting may still run. A command timeout the keep-alive imposed is
    /// removed, also when a problem already stopped the keep-alive (see ``startKeepAlive(_:)``); to disconnect, call
    /// ``close()`` directly instead, which stops the keep-alive and keeps that timeout for the disconnection.
    func stopKeepAlive() {
        stopKeepAlive(restoringTimeout: true)
    }
}

extension SMBClient {
    /// Stops the keep-alive, and removes the command timeout it imposed when `restoringTimeout` is `true`.
    ///
    /// Disconnection and `deinit` pass `false`: the context is about to be destroyed, a restored `0` would let the
    /// teardown wait for TCP to give up on a dead server, and nothing must be enqueued for it.
    func stopKeepAlive(restoringTimeout: Bool) {
        let (task, timeoutChanged) = protectedKeepAlive.withLock { registry -> (Task<Void, Never>?, Bool) in
            registry.generation += 1
            let task = registry.task
            registry.task = nil
            guard restoringTimeout else { return (task, false) }
            return (task, protectedCommandTimeout.withLock { $0.restoreAfterKeepAlive() })
        }
        task?.cancel()
        if timeoutChanged {
            applyCommandTimeoutInBackground()
        }
    }

    /// Brings the context's command timeout in line with ``protectedCommandTimeout``. The value is read on the queue,
    /// so whichever change is enqueued last, the context ends with the latest one.
    func applyCommandTimeoutInBackground() {
        guard let context = currentLiveContext() else { return }
        let commandTimeout = protectedCommandTimeout
        Bridge.setTimeoutInBackground(context: context) { commandTimeout.current.seconds }
    }
}

private extension SMBClient {
    func isCurrentKeepAlive(_ generation: UInt64) -> Bool {
        protectedKeepAlive.withLock { $0.generation == generation }
    }

    /// Clears the keep-alive that ended by itself, unless it was stopped or replaced meanwhile.
    ///
    /// The command timeout it imposed stays. A run ends by itself after a problem, when the connection is most likely
    /// broken, or because the connection is disconnecting: either way a `close()` may follow, and it must not run
    /// with no command timeout. An explicit ``stopKeepAlive()``, setting ``timeout``, or a new start changes it.
    func finishKeepAlive(_ generation: UInt64) {
        protectedKeepAlive.withLock { registry in
            guard registry.generation == generation else { return }
            registry.task = nil
        }
    }

    /// The operation count and last activity, or `nil` when the connection no longer takes operations.
    func keepAliveSnapshot() -> (activeCount: Int, lastActivity: UInt64)? {
        guard !closed else { return nil }
        return protectedOperations.withLock { state in
            state.phase == .accepting ? (state.activeCount, state.lastActivity) : nil
        }
    }

    func markActivity() {
        protectedOperations.withLock { $0.lastActivity = DispatchTime.now().uptimeNanoseconds }
    }

    /// Sends one echo that does not count as activity, against the deadline in force.
    ///
    /// The deadline uses the command timeout kept in Swift, so nothing waits on the context queue before the echo. The
    /// echo is stamped on the queue when it starts and when it finishes, and those stamps decide the outcome.
    func sendKeepAliveEcho(configuredTimeout: TimeInterval) async -> SMBKeepAliveEchoOutcome {
        await SMBMisuseScope.$assertsOnMisuse.withValue(false) {
            do {
                return try await withOperation(trackingActivity: false) {
                    let context = try requireContext()
                    let timeout = SMBKeepAliveEngine.effectiveTimeout(
                        configured: configuredTimeout,
                        connectionTimeoutSeconds: commandTimeoutSeconds
                    )
                    return await SMBKeepAliveEchoRace.run(timeout: timeout) { started, finished in
                        try await Bridge.echo(context: context, onStart: started, onFinish: finished)
                    }
                }
            }
            catch SMBMisuseError.clientUsedAfterClosing, SMBError.connectionClosed {
                return .stopped
            }
            catch {
                return .failed(error)
            }
        }
    }
}
