import Foundation
import SwiftSMB
import SwiftSMBEXIFKit

let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")
let connection = try await SMBClient(server, share: "Photos", credentials: credentials)
defer { try? await connection.close() }

let metadata = try await connection.imageMetadata(path: "2026/IMG_0001.JPG")

print("Camera: \(metadata.make ?? "unknown") \(metadata.model ?? "")")
print("Taken: \(metadata.dateTimeOriginal ?? "unknown")")

// The thumbnail is a small JPEG that the camera stored inside the photo. Not every image has one.
if let thumbnail = try await metadata.readThumbnail() {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("IMG_0001-thumbnail.jpg")
    try thumbnail.write(to: url)
    print("Thumbnail: \(thumbnail.count) bytes, saved to \(url.path)")
}
else {
    print("This photo has no embedded thumbnail")
}
