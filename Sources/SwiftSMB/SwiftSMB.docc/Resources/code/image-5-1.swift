import Foundation
import SwiftSMB
import SwiftSMBEXIFKit

let server = SMB.Server(host: "RASPBERRYPI.local")
let credentials = SMB.Credentials(user: "Anna", password: "1987")
let connection = try await SMB.connect(server: server, credentials: credentials, share: "Photos")
defer { try? await connection.disconnect() }

// The metadata is a value: change it, then write it back.
var metadata = try await connection.imageMetadata(at: "2026/IMG_0001.JPG")
metadata.ifd0.set(tagID: Tag.artist, value: .ascii("Anna"))

// Writes the edited image to another file and leaves the original as it was.
try await connection.writeImageMetadata(metadata, at: "2026/IMG_0001.JPG", to: "2026/IMG_0001-edited.JPG")

let edited = try await connection.imageMetadata(at: "2026/IMG_0001-edited.JPG")
print("Artist: \(edited.artist ?? "none")")
