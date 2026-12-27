import Foundation
import SwiftSMB
import SwiftSMBEXIFKit // Re-exports EXIFKit, so its types are available too.

let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")
let connection = try await SMBClient(server, share: "Photos", credentials: credentials)
defer { try? await connection.close() }

// Reads the metadata and the embedded thumbnail. Only the byte ranges that hold them cross the network.
let metadata = try await connection.imageMetadata(path: "2026/IMG_0001.JPG")

print("Camera: \(metadata.make ?? "unknown") \(metadata.model ?? "")")
print("Taken: \(metadata.dateTimeOriginal ?? "unknown")")
