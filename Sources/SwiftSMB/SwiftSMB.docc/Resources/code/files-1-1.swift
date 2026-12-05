import Foundation
import SwiftSMB

let server = SMB.Server(host: "RASPBERRYPI.local")
let credentials = SMB.Credentials(user: "Anna", password: "1987")
let connection = try await SMB.connect(server: server, credentials: credentials, share: "Documents")
defer { try? await connection.disconnect() }

// Creates "Tutorial" and, inside it, "Notes". Without `makePath: true` a missing parent folder is an error.
try await connection.makeDirectory(at: "Tutorial/Notes", makePath: true)
