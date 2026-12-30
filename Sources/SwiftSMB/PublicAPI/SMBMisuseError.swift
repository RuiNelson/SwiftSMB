import Foundation

/// A use of the library no correct program makes.
///
/// Debug builds stop at the misuse with an assertion failure, so it is found where it happens. Release builds throw
/// this error instead, so that neither a made-up value nor a step that never ran reaches the caller as a success.
///
/// Values no correct program passes, such as a non-positive timeout or block size, are not misuses of this kind: they
/// stop the process with a precondition failure in every build.
public enum SMBMisuseError: Swift.Error, LocalizedError, CustomStringConvertible, Equatable, Hashable, Sendable {
    /// An ``SMBClient``, or a file or directory handle opened from it, was used after the client's
    /// ``SMBClient/close()``.
    ///
    /// This includes an operation that was waiting for the connection when another task closed it. An operation already
    /// running on the connection fails with ``SMBError/connectionClosed`` instead.
    case clientUsedAfterClosing

    /// An ``SMBFile`` was used after its ``SMBFile/close()``.
    case fileUsedAfterClosing

    /// An ``SMBDirectory`` was used after its ``SMBDirectory/close()``.
    case directoryUsedAfterClosing

    /// A human-readable description of the misuse.
    public var description: String {
        switch self {
        case .clientUsedAfterClosing:
            "The SMB client was used after being closed."
        case .fileUsedAfterClosing:
            "The SMB file was used after being closed."
        case .directoryUsedAfterClosing:
            "The SMB directory was used after being closed."
        }
    }

    public var errorDescription: String? {
        description
    }
}

/// Whether a misuse stops a debug build.
///
/// `package`, not public, for the modules of this package that use a connection on their own behalf.
package enum SMBMisuseScope {
    /// `false` while the library uses a connection on its own behalf, such as a cache's control connection, a
    /// keep-alive, a watcher loop, a media loader, or a cleanup: a close that lands then is a race the library expects,
    /// not the caller's misuse. The operation still throws. Tests turn it off to observe what a release build throws.
    @TaskLocal package static var assertsOnMisuse = true

    /// Runs a last step of an operation whose outcome is already settled, and ignores its failure.
    ///
    /// A close may be what ended the operation. The app did not ask for this step, so it must not count as its misuse.
    package static func cleanUp(_ step: () async throws -> Void) async {
        await $assertsOnMisuse.withValue(false) {
            try? await step()
        }
    }
}

/// Stops a debug build at `error`, then throws it.
func smbMisuse(
    _ error: SMBMisuseError,
    asserts: Bool = SMBMisuseScope.assertsOnMisuse
) throws(SMBMisuseError) -> Never {
    if asserts {
        assertionFailure("SwiftSMB misuse: \(error.description)")
    }
    throw error
}

/// Stops a debug build at `error` without throwing, for non-throwing property accesses.
func smbMisuseAssertion(_ error: SMBMisuseError, asserts: Bool = SMBMisuseScope.assertsOnMisuse) {
    if asserts {
        assertionFailure("SwiftSMB misuse: \(error.description)")
    }
}
