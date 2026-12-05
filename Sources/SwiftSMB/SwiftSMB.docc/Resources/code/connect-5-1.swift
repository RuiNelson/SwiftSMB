import Foundation
import SwiftSMB

let server = SMB.Server(host: "RASPBERRYPI.local")
let credentials = SMB.Credentials(user: "Anna", password: "1987")

do {
    let connection = try await SMB.connect(server: server, credentials: credentials, share: "Documents")
    defer { try? await connection.disconnect() }

    print("Connected to \(connection.share) on \(connection.server.host)")

    for entry in try await connection.listDirectory() {
        let kind = entry.stat.type == .directory ? "folder" : "file  "
        print("\(kind)  \(entry.name)  (\(entry.stat.size) bytes)")
    }
}
catch SMB.Error.ntStatus(.logonFailure, _, _, _) {
    print("The user name or the password is wrong.")
}
catch SMB.Error.ntStatus(.badNetworkName, _, _, _) {
    print("The server has no share with that name.")
}
catch {
    print("Could not use the share: \(error)")
}
