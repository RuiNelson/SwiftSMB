import Foundation
import SwiftSMB
import SwiftSMBEXIFKit

let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")
let connection = try await SMBClient(server, share: "Photos", credentials: credentials)
defer { try? await connection.close() }

// The metadata is a value: change it, then write it back.
var metadata = try await connection.imageMetadata(path: "2026/IMG_0001.JPG")
metadata.ifd0.set(tagID: Tag.artist, value: .ascii("Anna"))

// Writes the edited image to another file and leaves the original as it was.
try await connection.writeImageMetadata(metadata, path: "2026/IMG_0001.JPG", to: "2026/IMG_0001-edited.JPG")

let edited = try await connection.imageMetadata(path: "2026/IMG_0001-edited.JPG")
print("Artist: \(edited.artist ?? "none")")
