#if canImport(AVFoundation) && !os(watchOS)
    import AVFoundation
    import Foundation
    import SwiftSMB
    import UniformTypeIdentifiers

    /// Answers AVFoundation's byte-range requests for one SMB file.
    ///
    /// Each loading request is served by its own task. All tasks share a single read-only file handle and read with
    /// ``SMBFile/pread(upTo:at:blockSize:)``, which never moves the handle's offset.
    ///
    /// AVFoundation doesn't cancel the requests of an asset it releases, so the tasks never retain the loader:
    /// releasing the asset releases the loader, and `deinit` cancels the tasks.
    @available(macOS 11, iOS 14, tvOS 14, macCatalyst 14, visionOS 1, *)
    final class MediaResourceLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
        /// The delegate queue. Loading requests are only touched on this queue.
        let queue: DispatchQueue

        /// The media type reported to AVFoundation.
        let contentType: UTType

        private let server: RequestServer
        private let lock = NSLock()
        private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]

        init(connection: any SMBClientProtocol, path: String, contentType: UTType) {
            let queue = DispatchQueue(label: "com.ruinelson.SwiftSMB.MediaResourceLoader")
            self.queue = queue
            self.contentType = contentType
            server = RequestServer(
                source: MediaSource(connection: connection, path: path),
                contentType: contentType,
                queue: queue
            )
        }

        /// The number of loading requests still being served.
        var servingRequestCount: Int {
            lock.withLock { tasks.count }
        }

        deinit {
            for task in tasks.values {
                task.cancel()
            }
        }

        func resourceLoader(
            _: AVAssetResourceLoader,
            shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
        ) -> Bool {
            let request = LoadingRequest(loadingRequest)
            let range = loadingRequest.dataRequest.map(RequestedRange.init)
            let id = ObjectIdentifier(loadingRequest)
            let server = server
            // Holding the lock while creating the task guarantees it is registered before it can remove itself. The
            // task captures the server, not the loader, so it never keeps the loader alive.
            lock.withLock {
                tasks[id] = Task { [weak self] in
                    // AVFoundation decides when to ask for data, so a close that lands meanwhile is not the app's
                    // misuse. The task that opens the file inherits this value from the request that starts it.
                    await SMBMisuseScope.$assertsOnMisuse.withValue(false) {
                        await server.serve(request, range: range)
                    }
                    self?.removeTask(id)
                }
            }
            return true
        }

        func resourceLoader(_: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {
            removeTask(ObjectIdentifier(loadingRequest))?.cancel()
        }

        @discardableResult
        private func removeTask(_ id: ObjectIdentifier) -> Task<Void, Never>? {
            lock.withLock { tasks.removeValue(forKey: id) }
        }
    }

    /// Serves loading requests without referencing their loader.
    @available(macOS 11, iOS 14, tvOS 14, macCatalyst 14, visionOS 1, *)
    private struct RequestServer: Sendable {
        let source: MediaSource
        let contentType: UTType
        /// The loader's delegate queue.
        let queue: DispatchQueue

        func serve(_ request: LoadingRequest, range: RequestedRange?) async {
            do {
                let file = try await source.prepared()
                let contentType = contentType
                onQueue(request) { loadingRequest in
                    if let info = loadingRequest.contentInformationRequest {
                        info.contentType = contentType.identifier
                        info.contentLength = Int64(clamping: file.size)
                        info.isByteRangeAccessSupported = true
                    }
                }

                if let range {
                    // A request at or past the end of the file has nothing to read and succeeds.
                    let start = min(range.start, file.size)
                    var offset = start
                    let end = range.toEnd ? file.size : min(range.end, file.size)
                    while offset < end {
                        try Task.checkCancellation()
                        guard let data = try await file.handle.pread(
                            upTo: min(file.blockSize, end - offset),
                            at: offset
                        ), !data.isEmpty else {
                            // The file was truncated after it was opened. Finishing the request normally would tell
                            // AVFoundation that it got every byte.
                            try Task.checkCancellation()
                            throw SMBFileTransferErrors.shortRead(expected: end - start, actual: offset - start)
                        }
                        onQueue(request) { $0.dataRequest?.respond(with: data) }
                        offset += FileOffset(data.count)
                    }
                }

                onQueue(request) { $0.finishLoading() }
            }
            catch is CancellationError {
                // AVFoundation cancelled the request, or released its asset, so it must not be finished.
            }
            catch {
                let failure = Self.loadingError(for: error)
                onQueue(request) { $0.finishLoading(with: failure) }
            }
        }

        /// Runs `body` on the delegate queue unless the request has already been cancelled or finished.
        private func onQueue(
            _ request: LoadingRequest,
            _ body: @escaping @Sendable (AVAssetResourceLoadingRequest) -> Void
        ) {
            queue.async {
                let loadingRequest = request.value
                guard !loadingRequest.isCancelled, !loadingRequest.isFinished else { return }
                body(loadingRequest)
            }
        }

        /// The error to finish a failed request with.
        ///
        /// AVFoundation keeps only the code of that error and reads it as a POSIX code, so an ``SMBError`` becomes the
        /// POSIX error that matches it.
        private static func loadingError(for error: any Error) -> any Error {
            if error is SMBMisuseError {
                return NSError(domain: NSPOSIXErrorDomain, code: Int(ENOTCONN))
            }
            if let transferError = error as? SMBFileTransferErrors {
                let code: Int32 = switch transferError {
                case .remoteFileNotFound, .remoteDirectoryNotFound, .localFileNotFound:
                    ENOENT
                case .remotePathIsADirectory:
                    EISDIR
                case .remotePathIsAFile:
                    ENOTDIR
                case .remoteFileAlreadyExists, .localFileAlreadyExists:
                    EEXIST
                case .transferCancelled:
                    ECANCELED
                case .shortRead, .shortWrite:
                    EIO
                }
                return NSError(domain: NSPOSIXErrorDomain, code: Int(code))
            }
            guard let error = error as? SMBError else {
                return error
            }
            return NSError(domain: NSPOSIXErrorDomain, code: Int(error.posixCode ?? EIO))
        }
    }

    /// Opens the SMB file once and shares the handle between all loading requests.
    private actor MediaSource {
        struct Prepared: Sendable {
            let handle: any SMBFileProtocol
            let size: FileSize
            let blockSize: FileSize
        }

        private let connection: any SMBClientProtocol
        private let path: String
        private var opening: Task<Prepared, any Error>?

        init(connection: any SMBClientProtocol, path: String) {
            self.connection = connection
            self.path = path
        }

        func prepared() async throws -> Prepared {
            // A request that reads nothing would otherwise succeed with what an earlier one learned.
            guard !connection.closed else {
                throw SMBError.connectionClosed
            }
            let task = opening ?? Task { [connection, path] in
                let handle = try await connection.openFile([.read], path: path)
                let size = try await handle.stat.size
                return Prepared(
                    handle: handle,
                    size: size,
                    blockSize: connection.acceptedReadBlockSize
                )
            }
            opening = task
            do {
                return try await task.value
            }
            catch {
                // Lets a later request retry, for example after a transient network error.
                if opening == task {
                    opening = nil
                }
                throw error
            }
        }
    }

    /// The part of a data request read on the delegate queue, so the serving task never touches it elsewhere.
    private struct RequestedRange: Sendable {
        let start: FileOffset
        let end: FileOffset
        let toEnd: Bool

        init(_ dataRequest: AVAssetResourceLoadingDataRequest) {
            start = FileOffset(clamping: dataRequest.currentOffset)
            let (end, overflow) = dataRequest.requestedOffset
                .addingReportingOverflow(Int64(dataRequest.requestedLength))
            self.end = overflow ? .max : FileOffset(clamping: end)
            toEnd = dataRequest.requestsAllDataToEndOfResource
        }
    }

    /// Carries a loading request to the serving task, which only hands it back to the delegate queue.
    private struct LoadingRequest: @unchecked Sendable {
        let value: AVAssetResourceLoadingRequest

        init(_ value: AVAssetResourceLoadingRequest) {
            self.value = value
        }
    }
#endif
