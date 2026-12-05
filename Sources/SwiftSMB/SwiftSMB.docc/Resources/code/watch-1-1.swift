import Foundation
import SwiftSMB

let server = SMB.Server(host: "RASPBERRYPI.local")
let credentials = SMB.Credentials(user: "Anna", password: "1987")
let connection = try await SMB.connect(server: server, credentials: credentials, share: "Documents")
defer { try? await connection.disconnect() }

try await connection.makeDirectory(at: "Tutorial/Inbox", makePath: true)

// The watcher is armed when `watchDirectory` returns, so changes made from now on are reported.
let watcher = try await connection.watchDirectory(at: "Tutorial/Inbox")

// A watcher is an AsyncSequence. Each element is the batch of changes of one notification.
let listener = Task {
    for try await changes in watcher {
        for change in changes {
            print("\(change.action): \(change.name)")
        }
    }
    print("The watcher stopped")
}
