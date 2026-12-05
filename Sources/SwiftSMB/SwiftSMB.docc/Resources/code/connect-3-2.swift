import Foundation
import SwiftSMB

let server = SMB.Server(host: "RASPBERRYPI.local")
let credentials = SMB.Credentials(user: "Anna", password: "1987")

// Hidden shares, whose names end in "$", are left out unless you ask for them.
let shares = try await SMB.listShares(server: server, credentials: credentials, includeHidden: true)

for share in shares {
    let hidden = share.isHidden ? " (hidden)" : ""
    let remark = share.remark.flatMap { $0.isEmpty ? nil : " – \($0)" } ?? ""
    print("\(share.name)\(hidden)\(remark)")
}
