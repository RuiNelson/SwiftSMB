@testable import SwiftSMB
import Foundation
import Testing
#if canImport(EXIFKit)
    import SwiftSMBEXIFKit
#endif

/// A connection that closes while an operation puts its new file in place through a backup, which it does when the
/// server refuses to replace the old one. The cleanup that is left must not count as a use after close.
@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBBackupSwapClosingTests {
    /// The operations that replace a file this way.
    enum Operation: CaseIterable {
        case upload
        #if canImport(EXIFKit)
            case imageEdit
        #endif
    }

    private static let old = makeImage("OLD-IMAGE")
    private static let other = Data("another client's".utf8)

    @Test(
        "a close before the backup is moved back leaves it there, and the operation throws why it failed",
        .timeLimit(.minutes(1)),
        arguments: Operation.allCases
    )
    func closeBeforeMovingBack(operation: Operation) async throws {
        try await withCachedConnections { connections in
            let path = "\(connections.directory)/photo.jpg"
            try await connections.truth.dumpToFile(Self.old, path: path)

            try await withFileHeldOpen(at: path) {
                let movedAway = connections.gated.hold(.didRename, path: path, after: true)
                let running = Task { try await Self.run(operation, on: connections.connection, path: path) }
                try await movedAway.waitUntilReached()

                // The place was free for a moment, and another client took it: the server refuses the last rename.
                try await connections.truth.dumpToFile(Self.other, path: path)
                let refused = connections.gated.hold(.invalidate, path: path)
                movedAway.open()
                try await refused.waitUntilReached()
                try await connections.connection.close()
                refused.open()

                let error = await #expect(throws: SMBError.self) { try await running.value }
                #expect(error?.ntStatus == .objectNameCollision)
            }
            #expect(try await connections.truth.loadFile(path: path) == Self.other)
            #expect(try await Self.siblingsHolding(Self.old, of: path, in: connections) == 1)
        }
    }

    @Test(
        "a close before the backup is removed leaves it there, and the operation succeeds",
        .timeLimit(.minutes(1)),
        arguments: Operation.allCases
    )
    func closeBeforeRemovingBackup(operation: Operation) async throws {
        try await withCachedConnections { connections in
            let path = "\(connections.directory)/photo.jpg"
            try await connections.truth.dumpToFile(Self.old, path: path)

            try await withFileHeldOpen(at: path) {
                let movedAway = connections.gated.hold(.didRename, path: path, after: true)
                let running = Task { try await Self.run(operation, on: connections.connection, path: path) }
                try await movedAway.waitUntilReached()

                let replaced = connections.gated.hold(.didRename, after: true)
                movedAway.open()
                try await replaced.waitUntilReached()
                try await connections.connection.close()
                replaced.open()

                try await running.value
            }
            let contents = try await connections.truth.loadFile(path: path)
            #expect(!contents.isEmpty)
            #expect(contents.range(of: Data("OLD-IMAGE".utf8)) == nil)
            #expect(try await Self.siblingsHolding(Self.old, of: path, in: connections) == 1)
        }
    }

    // MARK: Fixtures

    private static func run(_ operation: Operation, on connection: SMBClient, path: String) async throws {
        switch operation {
        case .upload:
            let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: local) }
            try Data("NEW".utf8).write(to: local)
            try await connection.upload(from: local, to: path, overwrite: true)
        #if canImport(EXIFKit)
            case .imageEdit:
                try await connection.removeImageMetadata(path: path)
        #endif
        }
    }

    /// How many other files in the directory of `path` hold `contents`.
    private static func siblingsHolding(
        _ contents: Data,
        of path: String,
        in connections: CachedConnections
    ) async throws -> Int {
        var count = 0
        for entry in try await connections.truth.listDirectory(path: connections.directory) {
            let sibling = "\(connections.directory)/\(entry.name)"
            if sibling != path, try await connections.truth.loadFile(path: sibling) == contents {
                count += 1
            }
        }
        return count
    }

    /// An image whose metadata names `make`, or just that name where there are no image edits.
    private static func makeImage(_ make: String) -> Data {
        #if canImport(EXIFKit)
            makeJPEG(make: make)
        #else
            Data(make.utf8)
        #endif
    }
}
