import Foundation
import SwiftSMB
import SwiftSMBEXIFKit

let server = SMB.Server(host: "RASPBERRYPI.local")
let credentials = SMB.Credentials(user: "Anna", password: "1987")
let connection = try await SMB.connect(server: server, credentials: credentials, share: "Photos")
defer { try? await connection.disconnect() }

// The same operations exist on file handles that you open yourself.
let source = try await connection.openFile(at: "2026/IMG_0001.JPG")
defer { try? await source.close() }

// This structure keeps the handle, to read the thumbnail later. Keep the handle open while you use it.
var metadata = try await source.imageMetadata()
metadata.ifd0.set(tagID: Tag.artist, value: .ascii("Anna"))

// The destination must be opened for reading and writing. EXIFKit truncates it and writes the new image.
let destination = try await connection.openFile(
    at: "2026/IMG_0001-handles.JPG",
    accessMode: .readWrite,
    options: [.create, .truncate]
)
defer { try? await destination.close() }

try await source.writeImageMetadata(metadata, to: destination)
