import Foundation
import SwiftSMB
import SwiftSMBEXIFKit

let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")
let connection = try await SMBClient(server, share: "Photos", credentials: credentials)
defer { try? await connection.close() }

// The same operations exist on file handles that you open yourself.
let source = try await connection.openFile([.read], path: "2026/IMG_0001.JPG")
defer { try? await source.close() }

// This structure keeps the handle, to read the thumbnail later. Keep the handle open while you use it.
var metadata = try await source.imageMetadata()
metadata.ifd0.set(tagID: Tag.artist, value: .ascii("Anna"))

// The destination must be opened for reading and writing. EXIFKit truncates it and writes the new image.
let destination = try await connection.openFile([.read, .write, .create, .truncate], path: "2026/IMG_0001-handles.JPG")
defer { try? await destination.close() }

try await source.writeImageMetadata(metadata, to: destination)
