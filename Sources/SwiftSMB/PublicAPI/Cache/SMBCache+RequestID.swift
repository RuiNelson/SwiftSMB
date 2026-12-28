import Foundation

public extension SMBCache {
    /// Identifies one request an ``SMBClient`` makes of its ``SMBBlockLevelReadCache``: a lookup, the store that
    /// may follow it, and the ``SMBBlockLevelReadCache/requestEnded(_:)`` that closes it.
    ///
    /// The connection makes a new identifier for every request. A cache uses it only to tell requests apart.
    struct RequestID: Hashable, Sendable {
        private let value: UInt64

        /// Creates an identifier that no other identifier created in this process shares.
        public init() {
            value = Self.counter.next()
        }

        private static let counter = ProcessUniqueCounter(label: "com.ruinelson.SwiftSMB.SMBCache.RequestID.counter")
    }
}
