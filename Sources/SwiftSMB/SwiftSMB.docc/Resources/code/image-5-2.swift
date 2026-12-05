import Foundation
import SwiftSMB
import SwiftSMBEXIFKit

let server = SMB.Server(host: "RASPBERRYPI.local")
let credentials = SMB.Credentials(user: "Anna", password: "1987")
let connection = try await SMB.connect(server: server, credentials: credentials, share: "Photos")
defer { try? await connection.disconnect() }

var metadata = try await connection.imageMetadata(at: "2026/IMG_0001.JPG")
metadata.ifd0.set(tagID: Tag.artist, value: .ascii("Anna"))

try await connection.writeImageMetadata(metadata, at: "2026/IMG_0001.JPG", to: "2026/IMG_0001-edited.JPG")

let edited = try await connection.imageMetadata(at: "2026/IMG_0001-edited.JPG")
print("Artist: \(edited.artist ?? "none")")

// Removes the EXIF, GPS, and interoperability structures that the format allows, and keeps the image readable.
// Use it before sharing a photo, to drop where it was taken.
try await connection.removeImageMetadata(at: "2026/IMG_0001.JPG", to: "2026/IMG_0001-shared.JPG")

let original = try await connection.stat(at: "2026/IMG_0001.JPG").size
let stripped = try await connection.stat(at: "2026/IMG_0001-shared.JPG").size
print("The shared copy is \(original - stripped) bytes smaller")
