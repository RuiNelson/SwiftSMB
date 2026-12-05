import Foundation
import SwiftSMB
import SwiftSMBEXIFKit

let server = SMB.Server(host: "RASPBERRYPI.local")
let credentials = SMB.Credentials(user: "Anna", password: "1987")
let connection = try await SMB.connect(server: server, credentials: credentials, share: "Photos")
defer { try? await connection.disconnect() }

let metadata = try await connection.imageMetadata(at: "2026/IMG_0001.JPG")

print("Camera: \(metadata.make ?? "unknown") \(metadata.model ?? "")")
print("Taken: \(metadata.dateTimeOriginal ?? "unknown")")

// The thumbnail is a small JPEG that the camera stored inside the photo. Not every image has one.
if let thumbnail = try await metadata.readThumbnail() {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("IMG_0001-thumbnail.jpg")
    try thumbnail.write(to: url)
    print("Thumbnail: \(thumbnail.count) bytes, saved to \(url.path)")
} else {
    print("This photo has no embedded thumbnail")
}
