import Foundation
import SwiftSMB
import Testing

/// The size of the large-transfer fixtures, in bytes.
///
/// Kept in a constant: comparing an optional against an arithmetic expression in `#expect` triggers a false
/// AddressSanitizer `stack-buffer-overflow` with the Swift 6.4 toolchain.
private let hundredMegabytes: UInt64 = 100 * 1024 * 1024

final class SendableBox<Value>: @unchecked Sendable {
    var value: Value
    init(_ value: Value) {
        self.value = value
    }
}

/// Collects progress reports from an asynchronous progress closure.
private actor ProgressRecorder {
    private(set) var reports: [UInt64] = []

    func record(_ transferred: UInt64) {
        reports.append(transferred)
    }
}

@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBConnectionTransferTests {
    @Test("leading slash in remote path is ignored")
    func leadingSlashInRemotePathIsIgnored() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let path = uniquePath("leading-slash") + ".txt"
        defer { try? await connection.deleteFile(path: path) }

        try await connection.dumpToFile(Data("ok".utf8), path: "/" + path)

        await #expect(try connection.loadFile(path: path) == Data("ok".utf8))
        await #expect(try connection.loadFile(path: "/" + path) == Data("ok".utf8))
    }

    @Test("upload file writes remote file")
    func uploadFileWritesRemoteFile() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("upload") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let local = try localTemporaryFileURL()
        defer { try? FileManager.default.removeItem(at: local) }

        let expected = Data((0 ..< 17).map { UInt8($0) })
        try expected.write(to: local)

        let progress = SendableBox<[UInt64]>([])
        let blockSizes = SendableBox<[FileSize]>([])
        try await connection
            .upload(from: local, to: remote, bufferSize: 4) { transferred, total, blockSize, elapsed in
                progress.value.append(transferred)
                blockSizes.value.append(blockSize)
                #expect(elapsed >= 0)
                #expect(total == UInt64(expected.count))
                return true
            }

        await #expect(try connection.loadFile(path: remote) == expected)
        #expect(progress.value.last == UInt64(expected.count))
        #expect(blockSizes.value.reduce(0, +) == expected.count)
    }

    @Test("atomic upload replaces existing remote file")
    func atomicUploadReplacesExistingRemoteFile() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("upload-replace") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let local = try localTemporaryFileURL()
        defer { try? FileManager.default.removeItem(at: local) }

        try await connection.dumpToFile(Data([0xAA, 0xBB, 0xCC]), path: remote)

        let expected = Data((0 ..< 11).map { UInt8(80 + $0) })
        try expected.write(to: local)

        try await connection.upload(from: local, to: remote, overwrite: true, bufferSize: 4) { _, _, _, _ in true }

        await #expect(try connection.loadFile(path: remote) == expected)
    }

    @Test("download file writes local file")
    func downloadFileWritesLocalFile() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("download") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let local = try localTemporaryFileURL()
        try? FileManager.default.removeItem(at: local)
        defer { try? FileManager.default.removeItem(at: local) }

        let expected = Data((0 ..< 19).map { UInt8(255 - $0) })
        try await connection.dumpToFile(expected, path: remote)

        let progress = SendableBox<[UInt64]>([])
        let blockSizes = SendableBox<[FileSize]>([])
        try await connection
            .download(from: remote, to: local, bufferSize: 5) { transferred, total, blockSize, elapsed in
                progress.value.append(transferred)
                blockSizes.value.append(blockSize)
                #expect(elapsed >= 0)
                #expect(total == UInt64(expected.count))
                return true
            }

        #expect(try Data(contentsOf: local) == expected)
        #expect(progress.value.last == UInt64(expected.count))
        #expect(blockSizes.value.reduce(0, +) == expected.count)
    }

    @Test("download with offset resumes into local file")
    func downloadWithOffsetResumesIntoLocalFile() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("download-resume") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let local = try localTemporaryFileURL()
        defer { try? FileManager.default.removeItem(at: local) }

        let expected = Data((0 ..< 10).map { UInt8($0) })
        try await connection.dumpToFile(expected, path: remote)
        try expected.prefix(4).write(to: local)

        let totals = SendableBox<[UInt64]>([])
        try await connection
            .download(
                from: remote,
                to: local,
                resume: true,
                bufferSize: 3
            ) { transferred, total, _, _ in
                totals.value.append(total)
                #expect(transferred <= total)
                return true
            }

        #expect(try Data(contentsOf: local) == expected)
        #expect(totals.value.last == 6)
    }

    @Test("upload with offset resumes from local file")
    func uploadWithOffsetResumesFromLocalFile() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("upload-resume") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let local = try localTemporaryFileURL()
        defer { try? FileManager.default.removeItem(at: local) }

        let expected = Data((0 ..< 10).map { UInt8($0) })
        try expected.write(to: local)
        try await connection.dumpToFile(expected.prefix(4), path: remote)

        let totals = SendableBox<[UInt64]>([])
        try await connection
            .upload(
                from: local,
                to: remote,
                resume: true,
                bufferSize: 3
            ) { transferred, total, _, _ in
                totals.value.append(total)
                #expect(transferred <= total)
                return true
            }

        await #expect(try connection.loadFile(path: remote) == expected)
        #expect(totals.value.last == 6)
    }

    @Test("nonatomic upload writes remote file")
    func nonatomicUploadWritesRemoteFile() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("upload-direct") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let local = try localTemporaryFileURL()
        defer { try? FileManager.default.removeItem(at: local) }

        let expected = Data((0 ..< 9).map { UInt8(42 + $0) })
        try expected.write(to: local)

        try await connection.upload(
            from: local,
            to: remote,
            atomic: false,
            bufferSize: 4
        ) { _, _, _, _ in true }

        await #expect(try connection.loadFile(path: remote) == expected)
    }

    @Test("nonatomic upload creates the remote file")
    func nonatomicUploadWithDefaultOptionsCreatesRemoteFile() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("upload-direct-new") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let local = try localTemporaryFileURL()
        defer { try? FileManager.default.removeItem(at: local) }

        let expected = Data((0 ..< 9).map { UInt8($0) })
        try expected.write(to: local)

        try await connection.upload(from: local, to: remote, atomic: false) { _, _, _, _ in true }

        await #expect(try connection.loadFile(path: remote) == expected)
    }

    @Test("nonatomic upload with overwrite replaces a longer remote file")
    func nonatomicUploadWithDefaultOptionsReplacesLongerRemoteFile() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("upload-direct-shorter") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }
        try await connection.dumpToFile(Data(repeating: 0xEE, count: 32), path: remote)

        let local = try localTemporaryFileURL()
        defer { try? FileManager.default.removeItem(at: local) }

        let expected = Data((0 ..< 9).map { UInt8($0) })
        try expected.write(to: local)

        try await connection.upload(from: local, to: remote, overwrite: true, atomic: false) { _, _, _, _ in true }

        await #expect(try connection.loadFile(path: remote) == expected)
    }

    @Test("nonatomic resumed upload keeps the remote prefix")
    func nonatomicResumedUploadKeepsRemotePrefix() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("upload-direct-resume") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let expected = Data((0 ..< 16).map { UInt8($0) })
        try await connection.dumpToFile(expected.prefix(8), path: remote)

        let local = try localTemporaryFileURL()
        defer { try? FileManager.default.removeItem(at: local) }
        try expected.write(to: local)

        try await connection.upload(
            from: local,
            to: remote,
            resume: true,
            atomic: false
        ) { _, _, _, _ in true }

        await #expect(try connection.loadFile(path: remote) == expected)
    }

    @Test("empty files transfer successfully")
    func emptyFilesTransferSuccessfully() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let uploadRemote = uniquePath("empty-upload") + ".bin"
        let downloadRemote = uniquePath("empty-download") + ".bin"
        defer {
            try? await connection.deleteFile(path: uploadRemote)
            try? await connection.deleteFile(path: downloadRemote)
        }

        let uploadLocal = try localTemporaryFileURL()
        let downloadLocal = try localTemporaryFileURL()
        try? FileManager.default.removeItem(at: downloadLocal)
        defer {
            try? FileManager.default.removeItem(at: uploadLocal)
            try? FileManager.default.removeItem(at: downloadLocal)
        }

        let uploadProgress = SendableBox<[UInt64]>([])
        try await connection
            .upload(
                from: uploadLocal,
                to: uploadRemote,
                bufferSize: 4
            ) { transferred, _, _, _ in
                uploadProgress.value.append(transferred)
                return true
            }
        await #expect(try connection.stat(path: uploadRemote)?.size == 0)
        #expect(uploadProgress.value.isEmpty)

        try await connection.dumpToFile(Data(), path: downloadRemote)
        let downloadProgress = SendableBox<[UInt64]>([])
        try await connection
            .download(
                from: downloadRemote,
                to: downloadLocal,
                bufferSize: 4
            ) { transferred, _, _, _ in
                downloadProgress.value.append(transferred)
                return true
            }
        #expect(try Data(contentsOf: downloadLocal).isEmpty)
        #expect(downloadProgress.value.isEmpty)
    }

    @Test("download stopped by the progress closure throws")
    func downloadStoppedByProgressThrows() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("download-cancel") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let local = try localTemporaryFileURL()
        try? FileManager.default.removeItem(at: local)
        defer { try? FileManager.default.removeItem(at: local) }

        try await connection.dumpToFile(Data((0 ..< 12).map { UInt8($0) }), path: remote)

        await #expect(throws: SMBFileTransferErrors.transferCancelled) {
            try await connection.download(from: remote, to: local, bufferSize: 4) { transferred, _, _, _ in
                transferred < 4
            }
        }

        #expect(!FileManager.default.fileExists(atPath: local.path))
    }

    @Test("upload stopped by the progress closure throws")
    func uploadStoppedByProgressThrows() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("upload-cancel") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let local = try localTemporaryFileURL()
        defer { try? FileManager.default.removeItem(at: local) }

        try Data((0 ..< 12).map { UInt8($0) }).write(to: local)

        await #expect(throws: SMBFileTransferErrors.transferCancelled) {
            try await connection.upload(from: local, to: remote, bufferSize: 4) { transferred, _, _, _ in
                transferred < 4
            }
        }

        #expect(try await connection.stat(path: remote) == nil)
    }

    @Test("upload with async progress awaits each report")
    func uploadWithAsyncProgressAwaitsEachReport() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("upload-async-progress") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let local = try localTemporaryFileURL()
        defer { try? FileManager.default.removeItem(at: local) }

        let expected = Data((0 ..< 10).map { UInt8($0) })
        try expected.write(to: local)

        let recorder = ProgressRecorder()
        try await connection.upload(from: local, to: remote, bufferSize: 4) { transferred, _, _, _ in
            await recorder.record(transferred)
            return true
        }

        await #expect(try connection.loadFile(path: remote) == expected)
        #expect(await recorder.reports == [4, 8, 10])
    }

    @Test("download with async progress awaits each report")
    func downloadWithAsyncProgressAwaitsEachReport() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("download-async-progress") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let local = try localTemporaryFileURL()
        try? FileManager.default.removeItem(at: local)
        defer { try? FileManager.default.removeItem(at: local) }

        let expected = Data((0 ..< 10).map { UInt8(200 + $0) })
        try await connection.dumpToFile(expected, path: remote)

        let recorder = ProgressRecorder()
        try await connection.download(from: remote, to: local, bufferSize: 4) { transferred, _, _, _ in
            await recorder.record(transferred)
            return true
        }

        #expect(try Data(contentsOf: local) == expected)
        #expect(await recorder.reports == [4, 8, 10])
    }

    @Test("async progress stopped by the progress closure throws")
    func asyncProgressStoppedByProgressThrows() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("async-progress-cancel") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let local = try localTemporaryFileURL()
        defer { try? FileManager.default.removeItem(at: local) }

        try Data((0 ..< 12).map { UInt8($0) }).write(to: local)

        let recorder = ProgressRecorder()
        await #expect(throws: SMBFileTransferErrors.transferCancelled) {
            try await connection.upload(from: local, to: remote, bufferSize: 4) { transferred, _, _, _ in
                await recorder.record(transferred)
                return transferred < 4
            }
        }

        #expect(await recorder.reports == [4])
        #expect(try await connection.stat(path: remote) == nil)

        try await connection.dumpToFile(Data((0 ..< 12).map { UInt8($0) }), path: remote)
        try FileManager.default.removeItem(at: local)

        let downloadRecorder = ProgressRecorder()
        await #expect(throws: SMBFileTransferErrors.transferCancelled) {
            try await connection.download(from: remote, to: local, bufferSize: 4) { transferred, _, _, _ in
                await downloadRecorder.record(transferred)
                return transferred < 4
            }
        }

        #expect(await downloadRecorder.reports == [4])
        #expect(!FileManager.default.fileExists(atPath: local.path))
    }

    @Test("download refuses to resume a local file longer than the remote one")
    func downloadRefusesToResumeLongerLocalFile() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("download-short-prefix") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let local = try localTemporaryFileURL()
        defer { try? FileManager.default.removeItem(at: local) }

        try await connection.dumpToFile(Data((0 ..< 8).map { UInt8($0) }), path: remote)
        try Data(repeating: 0xAA, count: 9).write(to: local)

        await #expect(throws: SMBError.invalidArgument(
            .remoteFileShorterThanResumeOffset,
            operation: "SMBClient.download"
        )) {
            try await connection
                .download(from: remote, to: local, resume: true, bufferSize: 4) { _, _, _, _ in
                    true
                }
        }
    }

    @Test("failed atomic download resume leaves no local temporary file")
    func failedAtomicDownloadResumeLeavesNoLocalTemporaryFile() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let local = directory.appendingPathComponent("partial.bin")
        try Data(repeating: 0xAA, count: TestContent.helloBytes.count + 1).write(to: local)

        await #expect(throws: SMBError.invalidArgument(
            .remoteFileShorterThanResumeOffset,
            operation: "SMBClient.download"
        )) {
            try await connection
                .download(from: TestContent.helloPath, to: local, resume: true) { _, _, _, _ in
                    true
                }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["partial.bin"])
    }

    @Test("an atomic upload cut off by a close throws what stopped it, and leaves the remote file as it was")
    func closeDuringAtomicUpload() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let directory = uniquePath("upload-close")
        try await connection.createDirectory(path: directory)
        // The temporary file stays there: the connection that would remove it is closed.
        defer { try? await connection.delete(path: directory) }
        let remote = "\(directory)/file.bin"
        try await connection.dumpToFile(Data([0xAA, 0xBB, 0xCC]), path: remote)

        let local = try localTemporaryFileURL()
        defer { try? FileManager.default.removeItem(at: local) }
        try Data(0 ..< 11).write(to: local)

        let uploading = try await connection.fork()
        let error = await #expect(throws: SMBFileTransferErrors.self) {
            try await uploading.upload(from: local, to: remote, overwrite: true, bufferSize: 4) { _, _, _, _ in
                try? await uploading.close()
                return false
            }
        }
        guard case .transferCancelled = error else {
            Issue.record("threw \(String(describing: error))")
            return
        }
        await #expect(try connection.loadFile(path: remote) == Data([0xAA, 0xBB, 0xCC]))
    }

    @Test("cancelled atomic upload resume leaves no remote temporary file")
    func cancelledAtomicUploadResumeLeavesNoRemoteTemporaryFile() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let directory = uniquePath("upload-resume-cancel")
        try await connection.createDirectory(path: directory)
        defer { try? await connection.delete(path: directory) }
        let remote = directory + "/file.bin"
        try await connection.dumpToFile(Data(repeating: 7, count: 16), path: remote)

        let local = try localTemporaryFileURL()
        defer { try? FileManager.default.removeItem(at: local) }
        try Data(repeating: 7, count: 32).write(to: local)

        // Cancelled up front, the upload first stops in the loop that seeds the temporary file with the remote prefix.
        let upload = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await connection.upload(from: local, to: remote, resume: true) { _, _, _, _ in true }
        }
        await #expect(throws: CancellationError.self) {
            try await upload.value
        }

        let names = try await connection.listDirectory(path: directory).map(\.name).filter { $0 != "." && $0 != ".." }
        #expect(names == ["file.bin"])
    }

    @Test("upload refuses to resume a remote file longer than the local one")
    func uploadRefusesToResumeLongerRemoteFile() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("upload-short-prefix") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let local = try localTemporaryFileURL()
        defer { try? FileManager.default.removeItem(at: local) }

        try Data((0 ..< 8).map { UInt8($0) }).write(to: local)
        try await connection.dumpToFile(Data(repeating: 0xAA, count: 9), path: remote)

        await #expect(throws: SMBError.invalidArgument(
            .offsetBeyondEndOfLocalFile,
            operation: "SMBClient.upload"
        )) {
            try await connection
                .upload(from: local, to: remote, resume: true, bufferSize: 4) { _, _, _, _ in
                    true
                }
        }
    }

    @Test("upload 100MB file")
    func upload100MBFile() async throws {
        let connection = try await SMBClient(
            SMBLocation(host: testServerHost),
            share: TestShare.public,
            configuration: SMBConfiguration()
        )
        defer { try? await connection.close() }

        let remote = uniquePath("upload-100mb") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let local = try localTemporaryFileURL()
        defer { try? FileManager.default.removeItem(at: local) }

        let chunk = Data((0 ..< 1024).map { UInt8($0 % 256) })
        let handle = try FileHandle(forWritingTo: local)
        for _ in 0 ..< (100 * 1024) {
            handle.write(chunk)
        }
        try handle.close()

        let progress = SendableBox<[UInt64]>([])
        try await connection.upload(from: local, to: remote) { transferred, total, _, _ in
            progress.value.append(transferred)
            #expect(total == hundredMegabytes)
            return true
        }

        let remoteStat = try #require(try await connection.stat(path: remote))
        #expect(remoteStat.size == hundredMegabytes)
        #expect(progress.value.last == hundredMegabytes)

        let file = try await connection.openFile([.read], path: remote)
        defer { try? await file.close() }
        let firstChunk = try await file.read(upTo: 1024)
        _ = try await file.seek(offset: 100 * 1024 * 1024 - 1024, from: .start)
        let lastChunk = try await file.read(upTo: 1024)
        #expect(firstChunk == chunk)
        #expect(lastChunk == chunk)
    }

    @Test("download 100MB file")
    func download100MBFile() async throws {
        let connection = try await SMBClient(
            SMBLocation(host: testServerHost),
            share: TestShare.public,
            configuration: SMBConfiguration()
        )
        defer { try? await connection.close() }

        let remote = uniquePath("download-100mb") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let local = try localTemporaryFileURL()
        try? FileManager.default.removeItem(at: local)
        defer { try? FileManager.default.removeItem(at: local) }

        let data = Data(repeating: 0xCD, count: 100 * 1024 * 1024)
        try await connection.dumpToFile(data, path: remote)

        let progress = SendableBox<[UInt64]>([])
        try await connection.download(from: remote, to: local) { transferred, total, _, _ in
            progress.value.append(transferred)
            #expect(total == hundredMegabytes)
            return true
        }

        let localSize = try (FileManager.default.attributesOfItem(atPath: local.path)[.size] as? NSNumber)?.uint64Value
        #expect(localSize == hundredMegabytes)
        #expect(progress.value.last == hundredMegabytes)

        let handle = try FileHandle(forReadingFrom: local)
        defer { try? handle.close() }
        let firstChunk = handle.readData(ofLength: 1024)
        handle.seek(toFileOffset: UInt64(100 * 1024 * 1024 - 1024))
        let lastChunk = handle.readData(ofLength: 1024)
        #expect(firstChunk == Data(repeating: 0xCD, count: 1024))
        #expect(lastChunk == Data(repeating: 0xCD, count: 1024))
    }

    @Test("interrupted upload and download resume to the original file")
    func interruptedUploadAndDownloadResume() async throws {
        let connection = try await SMBClient(
            SMBLocation(host: testServerHost),
            share: TestShare.public,
            configuration: SMBConfiguration()
        )
        defer { try? await connection.close() }

        let fileSize = 25 * 1024 * 1024
        let blockSize: UInt64 = 1024 * 1024
        let cancelAfter: UInt64 = 10 * 1024 * 1024

        let source = try localTemporaryFileURL()
        defer { try? FileManager.default.removeItem(at: source) }

        let chunk = Data((0 ..< 1024).map { UInt8($0 % 256) })
        let sourceHandle = try FileHandle(forWritingTo: source)
        for _ in 0 ..< (fileSize / chunk.count) {
            sourceHandle.write(chunk)
        }
        try sourceHandle.close()

        let remote = uniquePath("interrupted-upload") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        // Upload, interrupting partway through.
        let uploaded = SendableBox<UInt64>(0)
        await #expect(throws: SMBFileTransferErrors.transferCancelled) {
            try await connection
                .upload(
                    from: source,
                    to: remote,
                    atomic: false,
                    bufferSize: blockSize
                ) { transferred, _, _, _ in
                    uploaded.value = transferred
                    return transferred < cancelAfter
                }
        }

        #expect(uploaded.value > 0)
        #expect(uploaded.value < UInt64(fileSize))
        await #expect(try connection.stat(path: remote)?.size == uploaded.value)

        // Resume the upload from where it left off.
        try await connection
            .upload(
                from: source,
                to: remote,
                resume: true,
                atomic: false,
                bufferSize: blockSize
            ) { _, _, _, _ in true }

        await #expect(try connection.stat(path: remote)?.size == UInt64(fileSize))

        // Download, interrupting partway through.
        let destination = try localTemporaryFileURL()
        try? FileManager.default.removeItem(at: destination)
        defer { try? FileManager.default.removeItem(at: destination) }

        let downloaded = SendableBox<UInt64>(0)
        await #expect(throws: SMBFileTransferErrors.transferCancelled) {
            try await connection
                .download(
                    from: remote,
                    to: destination,
                    atomic: false,
                    bufferSize: blockSize
                ) { transferred, _, _, _ in
                    downloaded.value = transferred
                    return transferred < cancelAfter
                }
        }

        #expect(downloaded.value > 0)
        #expect(downloaded.value < UInt64(fileSize))
        let partialSize = try (FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?
            .uint64Value
        #expect(partialSize == downloaded.value)

        // Resume the download from where it left off.
        try await connection
            .download(
                from: remote,
                to: destination,
                resume: true,
                atomic: false,
                bufferSize: blockSize
            ) { _, _, _, _ in true }

        #expect(try Data(contentsOf: destination) == Data(contentsOf: source))
    }
}

@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBConnectionStreamTransferTests {
    @Test("stream upload uploads a stream of unknown length")
    func streamUploadUploadsStreamOfUnknownLength() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("stream-upload") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let expected = Data((0 ..< 10).map { UInt8($0) })
        let stream = InputStream(data: expected)

        let reports = SendableBox<[(transferred: UInt64, total: UInt64)]>([])
        try await connection
            .upload(from: stream, to: remote, bufferSize: 4) { transferred, total, _, _ in
                reports.value.append((transferred, total))
                return true
            }

        await #expect(try connection.loadFile(path: remote) == expected)
        #expect(reports.value.map(\.transferred) == [4, 8, 10])
        #expect(reports.value.map(\.total) == [4, 8, 10])
        #expect(stream.streamStatus != .closed)
    }

    @Test("stream upload stops after length and leaves the rest of the stream unread")
    func streamUploadStopsAfterLength() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("stream-upload-length") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let source = Data((0 ..< 20).map { UInt8(100 + $0) })
        let stream = InputStream(data: source)

        let reports = SendableBox<[(transferred: UInt64, total: UInt64)]>([])
        try await connection
            .upload(from: stream, to: remote, length: 10, bufferSize: 4) { transferred, total, _, _ in
                reports.value.append((transferred, total))
                return true
            }

        await #expect(try connection.loadFile(path: remote) == source.prefix(10))
        #expect(reports.value.map(\.transferred) == [4, 8, 10])
        #expect(reports.value.map(\.total) == [10, 10, 10])

        var rest = [UInt8](repeating: 0, count: 32)
        let count = stream.read(&rest, maxLength: rest.count)
        #expect(Data(rest.prefix(max(count, 0))) == source.suffix(10))
    }

    @Test("stream upload fails without leftovers when the stream ends before length")
    func streamUploadFailsWhenStreamEndsBeforeLength() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let directory = uniquePath("stream-upload-short")
        try await connection.createDirectory(path: directory)
        defer { try? await connection.delete(path: directory) }

        let stream = InputStream(data: Data(repeating: 1, count: 6))
        await #expect(throws: SMBFileTransferErrors.shortRead(expected: 10, actual: 6)) {
            try await connection
                .upload(from: stream, to: directory + "/file.bin", length: 10) { _, _, _, _ in true }
        }

        let names = try await connection.listDirectory(path: directory).map(\.name)
        #expect(names.isEmpty)
    }

    @Test(
        "stream upload resumes after the remote prefix, and drops what followed it",
        arguments: [true, false],
        [0, 2, 4, 6]
    )
    func streamUploadResumesAfterRemotePrefix(atomic: Bool, tailSize: Int) async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("stream-upload-resume") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let prefix = Data((0 ..< 8).map { UInt8($0) })
        let tail = Data((0 ..< tailSize).map { UInt8(8 + $0) })
        try await connection.dumpToFile(prefix + Data(repeating: 0xEE, count: 4), path: remote)

        try await connection.upload(
            from: InputStream(data: tail),
            to: remote,
            startFromFileOffset: 8,
            atomic: atomic,
            bufferSize: 4
        ) { _, _, _, _ in true }

        await #expect(try connection.loadFile(path: remote) == prefix + tail)
    }

    @Test("a stopped stream upload in place leaves only the prefix and the bytes it wrote")
    func stoppedStreamUploadInPlaceLeavesNoOldBytes() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("stream-upload-resume-stop") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let prefix = Data((0 ..< 8).map { UInt8($0) })
        let tail = Data((8 ..< 20).map { UInt8($0) })
        try await connection.dumpToFile(prefix + Data(repeating: 0xEE, count: 40), path: remote)

        await #expect(throws: SMBFileTransferErrors.transferCancelled) {
            try await connection.upload(
                from: InputStream(data: tail),
                to: remote,
                startFromFileOffset: 8,
                atomic: false,
                bufferSize: 4
            ) { _, _, _, _ in false }
        }

        await #expect(try connection.loadFile(path: remote) == prefix + tail.prefix(4))
    }

    @Test("stream upload offset requires the remote prefix")
    func streamUploadOffsetRequiresRemotePrefix() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("stream-upload-short-prefix") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }
        try await connection.dumpToFile(Data([0xAA, 0xBB]), path: remote)

        let expectedError = SMBError.invalidArgument(
            .remoteFileShorterThanResumeOffset,
            operation: "SMBClient.upload"
        )
        await #expect(throws: expectedError) {
            try await connection.upload(
                from: InputStream(data: Data([1, 2])),
                to: remote,
                startFromFileOffset: 4
            ) { _, _, _, _ in true }
        }
        await #expect(try connection.loadFile(path: remote) == Data([0xAA, 0xBB]))
    }

    @Test("stream upload cancellation leaves no remote file")
    func streamUploadCancellationLeavesNoRemoteFile() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("stream-upload-cancel") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let stream = InputStream(data: Data(repeating: 3, count: 12))
        await #expect(throws: SMBFileTransferErrors.transferCancelled) {
            try await connection.upload(from: stream, to: remote, bufferSize: 4) { transferred, _, _, _ in
                transferred < 4
            }
        }

        #expect(try await connection.stat(path: remote) == nil)
    }

    @Test("stream transfers reject a closed stream")
    func streamTransfersRejectClosedStream() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("stream-closed") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let input = InputStream(data: Data([1, 2, 3]))
        input.open()
        input.close()
        let uploadError = SMBError.posix(
            code: POSIXErrorCode.EBADF.rawValue,
            operation: "SMBClient.upload",
            message: "Stream is closed"
        )
        await #expect(throws: uploadError) {
            try await connection.upload(from: input, to: remote) { _, _, _, _ in true }
        }
        #expect(try await connection.stat(path: remote) == nil)

        try await connection.dumpToFile(Data([1, 2, 3]), path: remote)
        let output = OutputStream.toMemory()
        output.open()
        output.close()
        let downloadError = SMBError.posix(
            code: POSIXErrorCode.EBADF.rawValue,
            operation: "SMBClient.download",
            message: "Stream is closed"
        )
        await #expect(throws: downloadError) {
            try await connection.download(from: remote, to: output) { _, _, _, _ in true }
        }
    }

    @Test("stream download writes the remote file to a memory stream")
    func streamDownloadWritesToMemoryStream() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("stream-download") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let expected = Data((0 ..< 10).map { UInt8(200 + $0) })
        try await connection.dumpToFile(expected, path: remote)

        let stream = OutputStream.toMemory()
        defer { stream.close() }

        let progress = SendableBox<[UInt64]>([])
        try await connection
            .download(from: remote, to: stream, bufferSize: 4) { transferred, total, _, _ in
                progress.value.append(transferred)
                #expect(total == UInt64(expected.count))
                return true
            }

        let written = stream.property(forKey: .dataWrittenToMemoryStreamKey) as? Data
        #expect(written == expected)
        #expect(progress.value == [4, 8, 10])
        #expect(stream.streamStatus == .open)
    }

    @Test("stream download appends to an open stream from an offset")
    func streamDownloadAppendsToOpenStreamFromOffset() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("stream-download-resume") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let source = Data((0 ..< 10).map { UInt8($0) })
        try await connection.dumpToFile(source, path: remote)

        let stream = OutputStream.toMemory()
        stream.open()
        defer { stream.close() }
        let head = [UInt8]("head".utf8)
        #expect(stream.write(head, maxLength: head.count) == head.count)

        try await connection
            .download(
                from: remote,
                to: stream,
                startFromFileOffset: 6,
                bufferSize: 4
            ) { _, total, _, _ in
                #expect(total == 4)
                return true
            }

        let written = stream.property(forKey: .dataWrittenToMemoryStreamKey) as? Data
        #expect(written == Data(head) + source.suffix(4))
    }

    @Test("stream download cancellation keeps the bytes written so far")
    func streamDownloadCancellationKeepsWrittenBytes() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("stream-download-cancel") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let source = Data((0 ..< 12).map { UInt8($0) })
        try await connection.dumpToFile(source, path: remote)

        let stream = OutputStream.toMemory()
        defer { stream.close() }
        await #expect(throws: SMBFileTransferErrors.transferCancelled) {
            try await connection.download(from: remote, to: stream, bufferSize: 4) { transferred, _, _, _ in
                transferred < 4
            }
        }

        let written = stream.property(forKey: .dataWrittenToMemoryStreamKey) as? Data
        #expect(written == source.prefix(4))
    }

    @Test("stream download fails when the stream is full")
    func streamDownloadFailsWhenStreamIsFull() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("stream-download-full") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }
        try await connection.dumpToFile(Data(repeating: 9, count: 10), path: remote)

        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 4)
        defer { buffer.deallocate() }
        let stream = OutputStream(toBuffer: buffer, capacity: 4)
        defer { stream.close() }

        await #expect(throws: (any Error).self) {
            try await connection
                .download(from: remote, to: stream, bufferSize: 4) { _, _, _, _ in true }
        }
    }

    @Test("an actor can stream into an output stream it owns")
    func actorCanStreamIntoOwnStream() async throws {
        let connection = try await publicConnection()
        defer { try? await connection.close() }

        let remote = uniquePath("stream-download-actor") + ".bin"
        defer { try? await connection.deleteFile(path: remote) }

        let expected = Data("actor".utf8)
        try await connection.dumpToFile(expected, path: remote)

        let downloader = StreamDownloader()
        await #expect(try downloader.download(remote, using: connection) == expected)
    }
}

/// Keeps an output stream as actor state, so the test above checks that actors can pass their own streams to
/// `download`.
private actor StreamDownloader {
    private let stream = OutputStream.toMemory()

    func download(_ remote: String, using connection: SMBClient) async throws -> Data? {
        try await connection.download(from: remote, to: stream) { _, _, _, _ in true }
        return stream.property(forKey: .dataWrittenToMemoryStreamKey) as? Data
    }
}

private func publicConnection() async throws -> SMBClient {
    try await SMBClient(
        SMBLocation(host: testServerHost),
        share: TestShare.public,
        configuration: SMBConfiguration(blockSize: 4)
    )
}

private func localTemporaryFileURL() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    FileManager.default.createFile(atPath: url.path, contents: nil)
    return url
}
