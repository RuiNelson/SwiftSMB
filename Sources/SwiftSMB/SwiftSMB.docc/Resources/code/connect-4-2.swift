import Foundation
import SwiftSMB

let server = SMB.Server(host: "RASPBERRYPI.local")
let credentials = SMB.Credentials(user: "Anna", password: "1987")

let shares = try await SMB.listShares(server: server, credentials: credentials, includeHidden: true)

for share in shares {
    let hidden = share.isHidden ? " (hidden)" : ""
    let remark = share.remark.flatMap { $0.isEmpty ? nil : " – \($0)" } ?? ""
    print("\(share.name)\(hidden)\(remark)")
}

let connection = try await SMB.connect(server: server, credentials: credentials, share: "Documents")
defer { try? await connection.disconnect() }

print("Connected to \(connection.share) on \(connection.server.host)")

// The empty path is the root of the share.
let entries = try await connection.listDirectory()

for entry in entries {
    let kind = entry.stat.type == .directory ? "folder" : "file  "
    print("\(kind)  \(entry.name)  (\(entry.stat.size) bytes)")
}
