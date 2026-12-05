import Foundation
import SwiftSMB

let server = SMB.Server(host: "RASPBERRYPI.local")
let credentials = SMB.Credentials(user: "Anna", password: "1987")
let connection = try await SMB.connect(server: server, credentials: credentials, share: "Documents")
defer { try? await connection.disconnect() }

// Creates "Tutorial" and, inside it, "Notes". Without `makePath: true` a missing parent folder is an error.
try await connection.makeDirectory(at: "Tutorial/Notes", makePath: true)

switch try await connection.itemExists(at: "Tutorial/Notes") {
case .directory:
    print("Notes is a folder")
case .false:
    print("There is nothing at that path")
default:
    print("Notes is something else")
}
