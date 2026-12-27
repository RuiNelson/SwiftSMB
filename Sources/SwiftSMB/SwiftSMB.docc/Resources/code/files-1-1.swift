import Foundation
import SwiftSMB

let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")
let connection = try await SMBClient(server, share: "Documents", credentials: credentials)
defer { try? await connection.close() }

// Creates "Tutorial" and, inside it, "Notes". Without `makePath: true` a missing parent folder is an error.
try await connection.createDirectory(path: "Tutorial/Notes", makePath: true)
