import Foundation
import SwiftSMB

let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")

let shares = try await SMBClient.listShares(server, credentials: credentials, includeHidden: true)

for share in shares {
    let hidden = share.isHidden ? " (hidden)" : ""
    let remark = share.remark.flatMap { $0.isEmpty ? nil : " – \($0)" } ?? ""
    print("\(share.name)\(hidden)\(remark)")
}

// Opens a connection to one share. Disconnect when you are done with it.
let connection = try await SMBClient(server, share: "Documents", credentials: credentials)
defer { try? await connection.close() }

print("Connected to \(connection.share) on \(connection.server.host)")
