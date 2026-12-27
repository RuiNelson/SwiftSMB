import Foundation
import SwiftSMB
import SwiftSMBEXIFKit

let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")
let connection = try await SMBClient(server, share: "Photos", credentials: credentials)
defer { try? await connection.close() }

// Every read is a round trip. The conveniences read aligned blocks of 128 KiB; a RAW file may deserve bigger ones.
let metadata = try await connection.imageMetadata(
    path: "2026/IMG_0001.JPG",
    options: ReadOptions(readAheadBytes: 256 * 1024)
)
print(metadata.make ?? "unknown")

do {
    _ = try await connection.imageMetadata(path: "2026/not-a-photo.txt")
}
catch let error as SMBError {
    print("The share said no: \(error)")
}
catch {
    print("The file is not an image EXIFKit can read: \(error)")
}
