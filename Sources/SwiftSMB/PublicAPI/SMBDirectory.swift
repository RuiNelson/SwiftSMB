import Foundation

/// An open directory handle on an SMB share.
///
/// Iterate a directory directly with `for try await`, or step through it with ``readNext()``, ``tell()``,
/// ``seek(to:)``, and ``rewind()``. Using a directory handle after its ``close()``, or after its client's, is an
/// ``SMBMisuseError``.
public final class SMBDirectory: Identifiable, AsyncSequence, Sendable {
    public typealias Element = SMBDirectoryEntry

    /// An iterator that reads entries from an ``SMBDirectory`` using ``SMBDirectory/readNext()``.
    public struct AsyncIterator: AsyncIteratorProtocol {
        private let directory: SMBDirectory

        init(directory: SMBDirectory) {
            self.directory = directory
        }

        public mutating func next() async throws -> SMBDirectoryEntry? {
            try Task.checkCancellation()
            return try await directory.readNext()
        }
    }

    /// Tells this directory handle apart from any other.
    public let id = Foundation.UUID()

    /// The path used to open the directory.
    public let path: String

    let connection: SMBClient
    private let protectedHandle = ProtectedHandle<Bridge.DirectoryHandle>(
        label: "com.ruinelson.SwiftSMB.SMBDirectory.handle"
    )

    /// The live bridge directory handle, if the directory is still open.
    private var handle: Bridge.DirectoryHandle? {
        get {
            protectedHandle.current
        }
        set {
            protectedHandle.current = newValue
        }
    }

    /// Creates a public directory wrapper around an open bridge handle.
    init(connection: SMBClient, path: String, handle: Bridge.DirectoryHandle) {
        self.connection = connection
        self.path = path
        self.handle = handle
    }

    deinit {
        if let handle = takeHandle(), let context = connection.currentLiveContext() {
            Bridge.closeDirInBackground(context: context, directory: handle)
        }
    }

    /// Returns an asynchronous iterator over the remaining entries in this directory stream.
    public func makeAsyncIterator() -> AsyncIterator {
        AsyncIterator(directory: self)
    }

    /// A Boolean value indicating whether the directory handle is closed, or its client is.
    public var closed: Bool {
        handle == nil || connection.closed
    }

    /// Closes the directory handle.
    ///
    /// Calling this method more than once is allowed. Releasing a directory handle is local to `libsmb2` and sends no
    /// network request, so this method does not throw.
    public func close() async {
        guard let handle = takeHandle(),
              let context = connection.currentLiveContext() else {
            return
        }
        await SMBMisuseScope.$assertsOnMisuse.withValue(false) {
            try? await Bridge.closeDir(context: context, directory: handle)
        }
    }

    /// Reads the next directory entry.
    ///
    /// - Returns: The next entry, or `nil` when the directory stream is exhausted.
    /// - Throws: ``SMBMisuseError`` if the directory or client is closed, or ``SMBError``.
    public func readNext() async throws -> SMBDirectoryEntry? {
        try await connection.withOperation {
            let context = try connection.requireContext()
            let handle = try requireHandle()
            return try await Bridge.readDir(context: context, directory: handle).map {
                SMBDirectoryEntry($0, inDirectory: path)
            }
        }
    }

    /// Rewinds the directory stream to the beginning.
    ///
    /// - Throws: ``SMBMisuseError`` if the directory or client is closed, or ``SMBError``.
    public func rewind() async throws {
        try await connection.withOperation {
            let context = try connection.requireContext()
            let handle = try requireHandle()
            try await Bridge.rewindDir(context: context, directory: handle)
        }
    }

    /// Returns the current directory stream location.
    ///
    /// - Returns: A stream position that can be passed to ``seek(to:)``.
    /// - Throws: ``SMBMisuseError`` if the directory or client is closed, or ``SMBError``.
    public func tell() async throws -> Int {
        try await connection.withOperation {
            let context = try connection.requireContext()
            let handle = try requireHandle()
            return try await Bridge.tellDir(context: context, directory: handle)
        }
    }

    /// Moves the directory stream to a previous location.
    ///
    /// - Parameter location: A position returned by ``tell()``.
    /// - Throws: ``SMBMisuseError`` if the directory or client is closed, or ``SMBError``.
    public func seek(to location: Int) async throws {
        try await connection.withOperation {
            let context = try connection.requireContext()
            let handle = try requireHandle()
            try await Bridge.seekDir(context: context, directory: handle, location: location)
        }
    }

    /// Returns the live bridge handle or reports misuse if the directory is closed.
    private func requireHandle() throws -> Bridge.DirectoryHandle {
        try protectedHandle.require(orMisuse: .directoryUsedAfterClosing)
    }

    /// Takes ownership of the handle and marks the directory closed.
    private func takeHandle() -> Bridge.DirectoryHandle? {
        protectedHandle.take()
    }
}
