import Foundation
import SwiftSMB

// A server is a host name or an IP address. Add `port:` if it doesn't listen on the default port, 445.
let server = SMB.Server(host: "RASPBERRYPI.local")

// Credentials are kept apart from the configuration, and are only used to authenticate.
let credentials = SMB.Credentials(user: "Anna", password: "1987")
