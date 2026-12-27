import Foundation
import SwiftSMB

let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")
let connection = try await SMBClient(server, share: "Documents", credentials: credentials)
defer { try? await connection.close() }

try await connection.createDirectory(path: "Tutorial/Inbox", makePath: true)

// The watcher is armed when `watchDirectory` returns, so changes made from now on are reported.
let watcher = try await connection.watchDirectory(path: "Tutorial/Inbox")

// A watcher is an AsyncSequence. Each element is the batch of changes of one notification.
let listener = Task {
    for try await changes in watcher {
        for change in changes {
            print("\(change.action): \(change.name)")
        }
    }
    print("The watcher stopped")
}
