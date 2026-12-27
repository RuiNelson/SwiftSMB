import Foundation
import SwiftSMB

let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")

// Connects to the server, asks it for its disk shares, and disconnects before returning.
let shares = try await SMBClient.listShares(server, credentials: credentials)

for share in shares {
    print(share.name)
}
