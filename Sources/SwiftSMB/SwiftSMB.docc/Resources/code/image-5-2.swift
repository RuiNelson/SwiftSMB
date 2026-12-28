import Foundation
import SwiftSMB
import SwiftSMBEXIFKit

let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")
let connection = try await SMBClient(server, share: "Photos", credentials: credentials)
defer { try? await connection.close() }

var metadata = try await connection.imageMetadata(path: "2026/IMG_0001.JPG")
metadata.ifd0.set(tagID: Tag.artist, value: .ascii("Anna"))

try await connection.writeImageMetadata(metadata, path: "2026/IMG_0001.JPG", to: "2026/IMG_0001-edited.JPG")

let edited = try await connection.imageMetadata(path: "2026/IMG_0001-edited.JPG")
print("Artist: \(edited.artist ?? "none")")

// Removes the EXIF, GPS, and interoperability structures that the format allows, and keeps the image readable. Use it
// before sharing a photo, to drop where it was taken.
try await connection.removeImageMetadata(path: "2026/IMG_0001.JPG", to: "2026/IMG_0001-shared.JPG")

if let original = try await connection.stat(path: "2026/IMG_0001.JPG"),
   let stripped = try await connection.stat(path: "2026/IMG_0001-shared.JPG") {
    print("The shared copy is \(original.size - stripped.size) bytes smaller")
}
