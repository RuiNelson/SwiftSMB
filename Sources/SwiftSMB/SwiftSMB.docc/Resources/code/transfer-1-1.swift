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
