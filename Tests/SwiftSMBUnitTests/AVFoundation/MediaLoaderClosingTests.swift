#if canImport(AVFoundation) && !os(watchOS)
    @testable import SwiftSMB
    import AVFoundation
    import Foundation
    import SwiftSMBAVFoundation
    import Testing

    /// A connection that closes while a media loader uses it. The app cannot know when AVFoundation asks for data, so
    /// that must fail the request, not stop a debug build as a misuse.
    @Suite("Media loader and a closing connection", .timeLimit(.minutes(1)))
    struct MediaLoaderClosingTests {
        @available(macOS 13, iOS 16, tvOS 16, macCatalyst 16, visionOS 1, *)
        @Test(
            "a connection that closes just before an operation of the loader fails the request with ENOTCONN",
            arguments: [.openFile, .stat, .pread] as [InMemoryOperation]
        )
        func closesBeforeOperation(operation: InMemoryOperation) async throws {
            // The double answers until `operation` arrives, after the loader's own checks. Then a real connection
            // closes, and the operation goes to it.
            let connection = try Self.makeConnection()
            // Never dereferenced: the connection is closed before the file is used.
            let file = SMBFile(
                connection: connection,
                path: "movie.mp4",
                handle: Bridge.FileHandle(raw: OpaquePointer(bitPattern: 1)!)
            )
            let double = try await InMemoryClient("memory", share: "Share")
            try await double.dumpToFile(Data(count: 1000), path: "movie.mp4")
            let reached = Protected(false, label: "MediaLoaderClosingTests.reached")
            double.willPerform = { arrived in
                guard arrived == operation else { return }
                reached.current = true
                // It never reached a server, so the disconnection fails, and closes it all the same.
                try? await connection.close()
                #expect(connection.closed)
                switch operation {
                case .openFile:
                    _ = try await connection.openFile([.read], path: "movie.mp4")
                case .stat:
                    _ = try await file.stat
                case .pread:
                    _ = try await file.pread(upTo: 1000, at: 0)
                }
            }

            do {
                _ = try await double.makeAsset(path: "movie.mp4").load(.duration)
                Issue.record("Expected loading through a closed connection to fail")
            }
            catch {
                // AVFoundation keeps only the code, in an underlying POSIX error.
                let codes = sequence(first: error as NSError) { $0.userInfo[NSUnderlyingErrorKey] as? NSError }
                    .filter { $0.domain == NSPOSIXErrorDomain }
                    .map(\.code)
                #expect(codes.contains(Int(ENOTCONN)), "\(error)")
            }
            #expect(reached.current)
        }

        /// A connection to no server.
        private static func makeConnection() throws -> SMBClient {
            try SMBClient(
                server: SMBLocation(host: "server"),
                share: "share",
                configuration: SMBConfiguration(),
                credentials: nil,
                context: Bridge.createContext(),
                negotiatedDialect: .smb3_11,
                serverGUID: UUID(),
                sessionID: 1,
                maxReadSize: 65536,
                maxWriteSize: 65536
            )
        }
    }
#endif
