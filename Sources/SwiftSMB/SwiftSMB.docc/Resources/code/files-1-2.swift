import Foundation
import SwiftSMB

let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")
let connection = try await SMBClient(server, share: "Documents", credentials: credentials)
defer { try? await connection.close() }

// Creates "Tutorial" and, inside it, "Notes". Without `makePath: true` a missing parent folder is an error.
try await connection.createDirectory(path: "Tutorial/Notes", makePath: true)

switch try await connection.itemExists(path: "Tutorial/Notes") {
case .directory:
    print("Notes is a folder")
case .false:
    print("There is nothing at that path")
default:
    print("Notes is something else")
}
