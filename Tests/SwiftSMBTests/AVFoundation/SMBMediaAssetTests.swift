#if canImport(AVFoundation) && !os(watchOS)
    @testable import SwiftSMBAVFoundation
    import AVFoundation
    import Foundation
    import SwiftSMB
    import Testing
    import UniformTypeIdentifiers

    @Suite(.tags(.integration), .serverConcurrencyLimit)
    struct SMBMediaAssetTests {
        @available(macOS 13, iOS 16, tvOS 16, macCatalyst 16, visionOS 1, *)
        @Test("asset loads duration and tracks from an SMB file") func assetLoadsDurationAndTracks() async throws {
            try await withUploadedMovie { connection, path in
                let asset = connection.makeAsset(path: path)
                let duration = try await asset.load(.duration)
                #expect(abs(duration.seconds - Double(TestMovie.frameCount) / Double(TestMovie.framesPerSecond)) < 0.2)

                let tracks = try await asset.loadTracks(withMediaType: .video)
                #expect(tracks.count == 1)
            }
        }

        @available(macOS 13, iOS 16, tvOS 16, macCatalyst 16, visionOS 1, *)
        @Test("asset reader decodes every frame through byte-range requests") func assetReaderDecodesEveryFrame()
        async throws {
            try await withUploadedMovie { connection, path in
                let asset = connection.makeAsset(path: path)
                let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
                let reader = try AVAssetReader(asset: asset)
                let output = AVAssetReaderTrackOutput(
                    track: track,
                    outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                )
                reader.add(output)
                #expect(reader.startReading())

                var frames = 0
                while let sample = output.copyNextSampleBuffer() {
                    if CMSampleBufferGetImageBuffer(sample) != nil {
                        frames += 1
                    }
                }
                #expect(reader.status == .completed)
                #expect(frames == TestMovie.frameCount)
            }
        }

        @available(macOS 13, iOS 16, tvOS 16, macCatalyst 16, visionOS 1, *)
        @Test("player item becomes ready to play") func playerItemBecomesReadyToPlay() async throws {
            try await withUploadedMovie { connection, path in
                let item = connection.makePlayerItem(path: path)
                let player = AVPlayer(playerItem: item)
                defer { player.replaceCurrentItem(with: nil) }

                let deadline = Date().addingTimeInterval(15)
                while item.status == .unknown, Date() < deadline {
                    try await Task.sleep(nanoseconds: 20_000_000)
                }
                #expect(item.status == .readyToPlay, "\(String(describing: item.error))")
            }
        }

        @available(macOS 13, iOS 16, tvOS 16, macCatalyst 16, visionOS 1, *)
        @Test("explicit content type is used for files without an extension") func explicitContentType()
        async throws {
            try await withUploadedMovie(fileExtension: nil) { connection, path in
                let asset = connection.makeAsset(path: path, contentType: .mpeg4Movie)
                let tracks = try await asset.loadTracks(withMediaType: .video)
                #expect(tracks.count == 1)
            }
        }

        @available(macOS 13, iOS 16, tvOS 16, macCatalyst 16, visionOS 1, *)
        @Test("content type is inferred from registered extensions only") func contentTypeInference() async throws {
            let connection = try await mediaConnection()
            defer { try? await connection.close() }

            #expect(try contentType(of: connection.makeAsset(path: "Videos/holiday.MP4")) == .mpeg4Movie)
            #expect(try contentType(of: connection.makeAsset(path: "Videos/holiday")) == .movie)
            // `UTType(filenameExtension:)` returns a dynamic type, not `nil`, for an extension it doesn't know.
            #expect(try contentType(of: connection.makeAsset(path: "Videos/holiday.mp4.part")) == .movie)
        }

        @available(macOS 13, iOS 16, tvOS 16, macCatalyst 16, visionOS 1, *)
        @Test("missing file fails with a file-not-found error") func missingFileFailsToLoad() async throws {
            let connection = try await mediaConnection()
            defer { try? await connection.close() }

            let asset = connection.makeAsset(path: uniquePath("missing") + ".mp4")
            do {
                _ = try await asset.load(.duration)
                Issue.record("Expected loading a missing file to fail")
            }
            catch {
                #expect(posixCodes(in: error).contains(Int(ENOENT)), "\(error)")
            }
        }

        @available(macOS 13, iOS 16, tvOS 16, macCatalyst 16, visionOS 1, *)
        @Test("closed connection fails with a not-connected error") func closedConnectionFailsToLoad() async throws {
            let connection = try await mediaConnection()
            let asset = connection.makeAsset(path: uniquePath("closed") + ".mp4")
            try await connection.close()

            do {
                _ = try await asset.load(.duration)
                Issue.record("Expected loading through a closed connection to fail")
            }
            catch {
                #expect(posixCodes(in: error).contains(Int(ENOTCONN)), "\(error)")
            }
        }

        @available(macOS 13, iOS 16, tvOS 16, macCatalyst 16, visionOS 1, *)
        @Test("a file truncated after it was opened fails with an I/O error", arguments: [0, 20000] as [FileSize])
        func truncatedFileFailsToLoad(newSize: FileSize) async throws {
            try await withUploadedMovie { connection, path in
                let asset = connection.makeAsset(path: path)
                let loader = try #require(asset as? SMBMediaAsset).loader
                // The first request opens the file and reports its size, before the file shrinks.
                let delegate = InterruptingDelegate(loader: loader) {
                    try await connection.truncateFile(path: path, toSize: newSize)
                }
                asset.resourceLoader.setDelegate(delegate, queue: loader.queue)

                do {
                    _ = try await asset.load(.duration)
                    Issue.record("Expected loading a truncated file to fail")
                }
                catch {
                    #expect(posixCodes(in: error).contains(Int(EIO)), "\(error)")
                }
                #expect(delegate.interrupted)
            }
        }

        @available(macOS 13, iOS 16, tvOS 16, macCatalyst 16, visionOS 1, *)
        @Test("an empty file isn't reported as an I/O error") func emptyFileIsNotAnIOError() async throws {
            let connection = try await mediaConnection()
            defer { try? await connection.close() }
            let path = uniquePath("empty") + ".mp4"
            try await connection.dumpToFile(Data(), path: path)
            defer { await removeWhenReleased(path, on: connection) }

            do {
                _ = try await connection.makeAsset(path: path).load(.duration)
                Issue.record("Expected loading an empty file to fail")
            }
            catch {
                #expect(!posixCodes(in: error).contains(Int(EIO)), "\(error)")
            }
        }

        @available(macOS 15, iOS 18, tvOS 18, macCatalyst 18, visionOS 2, *)
        @Test("releasing a player item stops serving its requests", .timeLimit(.minutes(1)))
        func releasingPlayerItemStopsServingRequests() async throws {
            let connection = try await mediaConnection()
            defer { try? await connection.close() }

            // Five minutes long, so a seek near the end needs data the player hasn't buffered.
            let path = uniquePath("long-movie") + ".mp4"
            try await TestMovie.uploadRepeated(100, to: path, on: connection)
            defer { await removeWhenReleased(path, on: connection) }

            // Another connection holds a lock that a blocking lock on the media connection waits for. Every later
            // operation on the media connection, including the loader's reads, waits behind it.
            let owner = try await mediaConnection()
            defer { try? await owner.close() }
            let lockPath = uniquePath("stall") + ".txt"
            defer { try? await owner.deleteFile(path: lockPath) }
            try await owner.dumpToFile(Data("stall".utf8), path: lockPath)
            let ownerFile = try await owner.openFile([.read, .write], path: lockPath)
            defer { try? await ownerFile.close() }
            let stalledFile = try await connection.openFile([.read, .write], path: lockPath)
            defer { try? await stalledFile.close() }
            try await ownerFile.lock(.exclusive, nonBlocking: true)

            // No local may hold the asset or the loader strongly: the test checks that releasing the item frees them.
            var asset: AVURLAsset? = connection.makeAsset(path: path)
            weak let loader = (asset as? SMBMediaAsset)?.loader
            try #require(loader != nil)
            var item: AVPlayerItem? = asset.map { AVPlayerItem(asset: $0) }
            asset = nil
            item?.preferredForwardBufferDuration = 1
            var player: AVPlayer? = AVPlayer(playerItem: item)
            try #require(try await eventually(within: 15) { item?.status == .readyToPlay })

            let stall = Task { try await stalledFile.lock(.exclusive, nonBlocking: false) }
            // Ends the stall however the test exits, before the cleanup above needs the connection.
            defer { stall.cancel() }
            // Long enough for the server to answer the lock as pending.
            try await Task.sleep(nanoseconds: 1_000_000_000)

            let end = CMTime(seconds: 290, preferredTimescale: 600)
            player?.seek(to: end, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: { _ in })
            try #require(try await eventually { (loader?.servingRequestCount ?? 0) > 0 })

            player?.replaceCurrentItem(with: nil)
            player = nil
            item = nil
            // AVFoundation never cancels the requests of a released item, so the loader must stop serving them itself.
            #expect(try await eventually { loader == nil }, "The loader outlived its asset while serving a request")

            try await ownerFile.unlock()
            try await stall.value
            try await stalledFile.unlock()
        }

        /// Writes a small H.264 movie, uploads it, and runs `body` with its share-relative path.
        @available(macOS 13, iOS 16, tvOS 16, macCatalyst 16, visionOS 1, *)
        private func withUploadedMovie(
            fileExtension: String? = "mp4",
            _ body: (SMBClient, String) async throws -> Void
        ) async throws {
            let connection = try await mediaConnection()
            defer { try? await connection.close() }

            let path = uniquePath("movie") + (fileExtension.map { "." + $0 } ?? "")
            try await TestMovie.upload(to: path, on: connection)
            defer { await removeWhenReleased(path, on: connection) }

            try await body(connection, path)
        }
    }

    /// Hands requests to a loader, running `interruption` once, between the first request and the second.
    @available(macOS 13, iOS 16, tvOS 16, macCatalyst 16, visionOS 1, *)
    private final class InterruptingDelegate: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
        private let loader: MediaResourceLoader
        private let interruption: @Sendable () async throws -> Void
        // Only used on the delegate queue.
        private var requestCount = 0
        private let lock = NSLock()
        private var interruptionSucceeded = false

        init(loader: MediaResourceLoader, interruption: @escaping @Sendable () async throws -> Void) {
            self.loader = loader
            self.interruption = interruption
        }

        /// Whether the interruption ran to its end.
        var interrupted: Bool {
            lock.withLock { interruptionSucceeded }
        }

        func resourceLoader(
            _ resourceLoader: AVAssetResourceLoader,
            shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
        ) -> Bool {
            requestCount += 1
            if requestCount == 2 {
                let finished = DispatchSemaphore(value: 0)
                Task { [self] in
                    defer { finished.signal() }
                    guard await (try? interruption()) != nil else { return }
                    lock.withLock { interruptionSucceeded = true }
                }
                finished.wait()
            }
            return loader.resourceLoader(
                resourceLoader,
                shouldWaitForLoadingOfRequestedResource: loadingRequest
            )
        }

        func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
            loader.resourceLoader(resourceLoader, didCancel: request)
        }
    }

    /// Removes `path`, retrying while AVFoundation still holds the file open.
    ///
    /// The asset's loader keeps one read handle open until AVFoundation releases it, and the server refuses to delete a
    /// file that is open (`STATUS_SHARING_VIOLATION`).
    private func removeWhenReleased(_ path: String, on connection: SMBClient) async {
        for _ in 0 ..< 30 {
            if await (try? connection.deleteFile(path: path)) != nil {
                return
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    /// A small block size makes AVFoundation's requests span several positional reads.
    private func mediaConnection() async throws -> SMBClient {
        try await SMBClient(
            SMBLocation(host: testServerHost),
            share: TestShare.public,
            configuration: SMBConfiguration(blockSize: 16 * 1024)
        )
    }

    /// Polls `condition` until it holds or `seconds` pass, and returns whether it holds.
    private func eventually(within seconds: TimeInterval = 5, _ condition: () -> Bool) async throws -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        return condition()
    }

    /// The media type the asset reports to AVFoundation.
    @available(macOS 11, iOS 14, tvOS 14, macCatalyst 14, visionOS 1, *)
    private func contentType(of asset: AVURLAsset) throws -> UTType {
        try #require(asset as? SMBMediaAsset).loader.contentType
    }

    /// The POSIX codes in `error` and its underlying errors.
    ///
    /// AVFoundation wraps a loading failure in its own error and keeps only its code, as a POSIX underlying error.
    private func posixCodes(in error: any Error) -> [Int] {
        var codes: [Int] = []
        var current: NSError? = error as NSError
        while let error = current {
            if error.domain == NSPOSIXErrorDomain {
                codes.append(error.code)
            }
            current = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return codes
    }
#endif
