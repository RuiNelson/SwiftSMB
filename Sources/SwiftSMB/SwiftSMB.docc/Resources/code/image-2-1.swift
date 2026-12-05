import Foundation
import SwiftSMB
import SwiftSMBEXIFKit // Re-exports EXIFKit, so its types are available too.

let server = SMB.Server(host: "RASPBERRYPI.local")
let credentials = SMB.Credentials(user: "Anna", password: "1987")
let connection = try await SMB.connect(server: server, credentials: credentials, share: "Photos")
defer { try? await connection.disconnect() }

// Reads the metadata and the embedded thumbnail. Only the byte ranges that hold them cross the network.
let metadata = try await connection.imageMetadata(at: "2026/IMG_0001.JPG")

print("Camera: \(metadata.make ?? "unknown") \(metadata.model ?? "")")
print("Taken: \(metadata.dateTimeOriginal ?? "unknown")")
