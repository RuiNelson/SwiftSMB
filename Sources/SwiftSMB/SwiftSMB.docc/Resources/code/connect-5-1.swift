import Foundation
import SwiftSMB

let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")

do {
    let connection = try await SMBClient(server, share: "Documents", credentials: credentials)
    defer { try? await connection.close() }

    print("Connected to \(connection.share) on \(connection.server.host)")

    for entry in try await connection.listDirectory() {
        let kind = entry.stat.type == .directory ? "folder" : "file  "
        print("\(kind)  \(entry.name)  (\(entry.stat.size) bytes)")
    }
}
catch SMBError.ntStatus(.logonFailure, _, _, _) {
    print("The user name or the password is wrong.")
}
catch SMBError.ntStatus(.badNetworkName, _, _, _) {
    print("The server has no share with that name.")
}
catch {
    print("Could not use the share: \(error)")
}
