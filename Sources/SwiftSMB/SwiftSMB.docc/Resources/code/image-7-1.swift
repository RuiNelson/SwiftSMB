import Foundation
import SwiftSMB
import SwiftSMBEXIFKit

let server = SMB.Server(host: "RASPBERRYPI.local")
let credentials = SMB.Credentials(user: "Anna", password: "1987")
let connection = try await SMB.connect(server: server, credentials: credentials, share: "Photos")
defer { try? await connection.disconnect() }

// Every read is a round trip. The conveniences read aligned blocks of 128 KiB; a RAW file may deserve bigger ones.
let metadata = try await connection.imageMetadata(
    at: "2026/IMG_0001.JPG",
    options: ReadOptions(readAheadBytes: 256 * 1024)
)
print(metadata.make ?? "unknown")

do {
    _ = try await connection.imageMetadata(at: "2026/not-a-photo.txt")
}
catch let error as SMB.Error {
    print("The share said no: \(error)")
}
catch {
    print("The file is not an image EXIFKit can read: \(error)")
}
