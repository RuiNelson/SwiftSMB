import Foundation
import SwiftSMB

let server = SMB.Server(host: "RASPBERRYPI.local")
let credentials = SMB.Credentials(user: "Anna", password: "1987")

// Connects to the server, asks it for its disk shares, and disconnects before returning.
let shares = try await SMB.listShares(server: server, credentials: credentials)

for share in shares {
    print(share.name)
}
