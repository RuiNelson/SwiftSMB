#if canImport(Android)
    import Android
#endif
import Foundation
import SMB2
#if os(Windows)
    import WinSDK
#endif

extension Bridge {
    /// Starts Winsock on Windows, which libsmb2 expects its host to have done (it only reports "Please call
    /// WSAStartup()" when a connection is attempted without it). Does nothing elsewhere.
    ///
    /// Runs once, before the first context is created.
    static let installNetworking: Void = {
        #if os(Windows)
            var data = WSADATA()
            // A failure surfaces as libsmb2's own connection error, with Winsock's message.
            _ = WSAStartup(WORD(0x0202), &data)
        #endif
    }()

    /// Waits until the context's socket is ready for what libsmb2 wants to do next, or `timeoutMilliseconds` pass, and
    /// returns the events to hand to `smb2_service`.
    ///
    /// Without a connection, polling ignores the descriptor, so a loop that waits on it would never finish; this throws
    /// ``noConnectionError(operation:)`` instead, as libsmb2's own synchronous wait loop fails in this case too. An
    /// interrupted wait is retried.
    ///
    /// - Parameter failureMessage: The message of the error thrown when the wait itself fails.
    static func waitForConnectionEvents(
        context: Context,
        timeoutMilliseconds: Int32,
        failureMessage: String
    ) throws -> Int32 {
        #if os(Windows)
            var pfd = WSAPOLLFD()
            pfd.fd = smb2_get_fd(context.raw)
            guard pfd.fd != INVALID_SOCKET else {
                throw noConnectionError(operation: "smb2_service")
            }
            pfd.events = SHORT(truncatingIfNeeded: smb2_which_events(context.raw))
            let rc = withUnsafeMutablePointer(to: &pfd) { WSAPoll($0, 1, timeoutMilliseconds) }
            if rc == SOCKET_ERROR {
                throw SMBError.posix(code: WSAGetLastError(), operation: "poll", message: failureMessage)
            }
            return Int32(pfd.revents)
        #else
            var pfd = pollfd()
            pfd.fd = smb2_get_fd(context.raw)
            guard pfd.fd >= 0 else {
                throw noConnectionError(operation: "smb2_service")
            }
            pfd.events = Int16(smb2_which_events(context.raw))

            var rc: Int32 = 0
            repeat {
                rc = withUnsafeMutablePointer(to: &pfd) { poll($0, 1, timeoutMilliseconds) }
            }
            while rc < 0 && errno == EINTR

            if rc < 0 {
                throw SMBError.posix(code: errno, operation: "poll", message: failureMessage)
            }
            return Int32(pfd.revents)
        #endif
    }

    /// The descriptor that stands for no socket (`SMB2_INVALID_SOCKET`).
    static var noSocket: t_socket {
        #if os(Windows)
            INVALID_SOCKET
        #else
            -1
        #endif
    }

    /// Whether `socket` is a socket rather than ``noSocket``.
    static func isValidSocket(_ socket: t_socket) -> Bool {
        #if os(Windows)
            socket != INVALID_SOCKET
        #else
            socket >= 0
        #endif
    }

    /// Whether the events a wait returned for a socket say that it failed: its connection attempt, while it connects.
    static func isSocketFailure(events: Int32) -> Bool {
        events & (Int32(POLLERR) | Int32(POLLHUP) | Int32(POLLNVAL)) != 0
    }

    /// Waits until one of `sockets` is ready for `events`, or `timeoutMilliseconds` pass, and returns the events of
    /// each, in the same order.
    ///
    /// An interrupted wait returns no events, so the caller checks its deadline and waits again. `sockets` must not be
    /// empty.
    ///
    /// - Parameter failureMessage: The message of the error thrown when the wait itself fails.
    static func waitForEvents(
        sockets: [t_socket],
        events: Int32,
        timeoutMilliseconds: Int32,
        failureMessage: String
    ) throws -> [Int32] {
        #if os(Windows)
            var descriptors = sockets.map { WSAPOLLFD(fd: $0, events: SHORT(truncatingIfNeeded: events), revents: 0) }
            if WSAPoll(&descriptors, ULONG(descriptors.count), timeoutMilliseconds) == SOCKET_ERROR {
                throw SMBError.posix(code: WSAGetLastError(), operation: "poll", message: failureMessage)
            }
        #else
            var descriptors = sockets.map { pollfd(fd: $0, events: Int16(truncatingIfNeeded: events), revents: 0) }
            if poll(&descriptors, nfds_t(descriptors.count), timeoutMilliseconds) < 0 {
                guard errno == EINTR else {
                    throw SMBError.posix(code: errno, operation: "poll", message: failureMessage)
                }
                return sockets.map { _ in 0 }
            }
        #endif
        return descriptors.map { Int32($0.revents) }
    }
}

extension Bridge {
    /// The values of the `O_*` flags `smb2_open` understands, as libsmb2 itself sees them.
    enum OpenFlagValues {
        #if os(Windows)
            // The CRT's own names: `O_RDONLY` and the like exist only when its non-standard names are enabled. The CRT
            // has no `O_SYNC` or `O_DIRECTORY`, so the configuration header
            // (`Sources/libsmb2/include/windows-config.h`) defines them, and libsmb2 and this module read the same
            // values.
            static let readOnly = Int32(_O_RDONLY)
            static let writeOnly = Int32(_O_WRONLY)
            static let readWrite = Int32(_O_RDWR)
            static let create = Int32(_O_CREAT)
            static let exclusive = Int32(_O_EXCL)
            static let truncate = Int32(_O_TRUNC)
            static let append = Int32(_O_APPEND)
            static let synchronous = Int32(O_SYNC)
            static let directory = Int32(O_DIRECTORY)
        #else
            static let readOnly = Int32(O_RDONLY)
            static let writeOnly = Int32(O_WRONLY)
            static let readWrite = Int32(O_RDWR)
            static let create = Int32(O_CREAT)
            static let exclusive = Int32(O_EXCL)
            static let truncate = Int32(O_TRUNC)
            static let append = Int32(O_APPEND)
            static let synchronous = Int32(O_SYNC)
            static let directory = Int32(O_DIRECTORY)
        #endif
    }
}
