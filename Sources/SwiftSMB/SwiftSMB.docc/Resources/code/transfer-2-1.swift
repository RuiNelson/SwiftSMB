import Foundation
import SwiftSMB

let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")
let connection = try await SMBClient(server, share: "Documents", credentials: credentials)
defer { try? await connection.close() }

// A scratch folder on this computer, with a file of 8 MiB to upload.
let localFolder = FileManager.default.temporaryDirectory.appendingPathComponent("SMBTutorial", isDirectory: true)
try FileManager.default.createDirectory(at: localFolder, withIntermediateDirectories: true)

let sourceURL = localFolder.appendingPathComponent("archive.bin")
try Data((0 ..< 8 * 1024 * 1024).map { UInt8(truncatingIfNeeded: $0) }).write(to: sourceURL)

// Copies the file to the share, one block of up to 1 MiB at a time. The progress closure runs after every block; return
// `false` from it to stop.
try await connection.upload(
    from: sourceURL,
    to: "Tutorial/archive.bin",
    overwrite: true,
    maxBlockSize: 1_048_576
) { completed, total, _, _ in
    print("Uploaded \(completed * 100 / max(total, 1))%")
    return true
}
