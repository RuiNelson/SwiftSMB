import Foundation
import SwiftSMB

let server = SMB.Server(host: "RASPBERRYPI.local")
let credentials = SMB.Credentials(user: "Anna", password: "1987")
let connection = try await SMB.connect(server: server, credentials: credentials, share: "Documents")
defer { try? await connection.disconnect() }

// A scratch folder on this computer, with a file of 8 MiB to upload.
let localFolder = FileManager.default.temporaryDirectory.appendingPathComponent("SMBTutorial", isDirectory: true)
try FileManager.default.createDirectory(at: localFolder, withIntermediateDirectories: true)

let sourceURL = localFolder.appendingPathComponent("archive.bin")
try Data((0 ..< 8 * 1024 * 1024).map { UInt8(truncatingIfNeeded: $0) }).write(to: sourceURL)

// The last two arguments are the speed of the latest block and the average speed, in bytes per second.
try await connection.uploadFile(
    local: sourceURL,
    remote: "Tutorial/archive.bin",
    maxBlockSize: 1_048_576,
    makePath: true
) { completed, total, lastBlockSpeed, averageSpeed in
    let speed = 0.5 * lastBlockSpeed + 0.5 * averageSpeed // Bytes per second.
    print("Uploaded \(completed * 100 / max(total, 1))% at \(Int(speed / 1_000_000)) MB/s")
    return true
}

// Reads both files, block by block, and tells you whether they are the same.
let uploaded = try await connection.compareFiles(local: sourceURL, remote: "Tutorial/archive.bin")
print("The upload is intact: \(uploaded)")

// The download goes to a temporary file first and is moved into place when it is complete.
let downloadURL = localFolder.appendingPathComponent("archive-copy.bin")
try await connection.downloadFile(
    remote: "Tutorial/archive.bin",
    local: downloadURL,
    maxBlockSize: 1_048_576
) { completed, total, _, _ in
    print("Downloaded \(completed * 100 / max(total, 1))%")
    return true
}

try print(Data(contentsOf: downloadURL) == Data(contentsOf: sourceURL))

// Cancelling the task stops the transfer between blocks, removes the temporary file, and throws.
let transfer = Task {
    try await connection.downloadFile(
        remote: "Tutorial/archive.bin",
        local: localFolder.appendingPathComponent("never.bin")
    ) { _, _, _, _ in
        true
    }
}

transfer.cancel()

do {
    try await transfer.value
}
catch is CancellationError {
    print("The download was cancelled")
}

// A progress closure that uses `await` can report to an actor. The transfer waits for it before the next block.
actor ProgressLog {
    private(set) var percent = 0

    func update(completed: UInt64, total: UInt64) {
        percent = Int(completed * 100 / max(total, 1))
    }
}

let log = ProgressLog()
try await connection.downloadFile(
    remote: "Tutorial/archive.bin",
    local: localFolder.appendingPathComponent("logged.bin")
) { completed, total, _, _ in
    await log.update(completed: completed, total: total)
    return true
}

await print("Finished at \(log.percent)%")

// Streams move bytes without a local file in between. The caller owns the stream and closes it.
let payload = Data("Hello, SMB!".utf8)
let input = InputStream(data: payload)
try await connection.streamToRemote(
    remote: "Tutorial/hello.txt",
    stream: input,
    length: UInt64(payload.count)
) { _, _, _, _ in true }
input.close()

let output = OutputStream.toMemory()
try await connection.streamFromRemote(remote: "Tutorial/hello.txt", stream: output) { _, _, _, _ in true }
let received = output.property(forKey: .dataWrittenToMemoryStreamKey) as? Data
output.close()
print(String(decoding: received ?? Data(), as: UTF8.self))

try await connection.removeItem(at: "Tutorial")
try FileManager.default.removeItem(at: localFolder)
