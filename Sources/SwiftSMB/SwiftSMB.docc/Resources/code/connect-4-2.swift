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

let connection = try await SMBClient(server, share: "Documents", credentials: credentials)
defer { try? await connection.close() }

print("Connected to \(connection.share) on \(connection.server.host)")

// The empty path is the root of the share.
let entries = try await connection.listDirectory()

for entry in entries {
    let kind = entry.stat.type == .directory ? "folder" : "file  "
    print("\(kind)  \(entry.name)  (\(entry.stat.size) bytes)")
}
