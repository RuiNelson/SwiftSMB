import Foundation
import SwiftSMB

let server = SMB.Server(host: "RASPBERRYPI.local")
let credentials = SMB.Credentials(user: "Anna", password: "1987")
let connection = try await SMB.connect(server: server, credentials: credentials, share: "Documents")
defer { try? await connection.disconnect() }

try await connection.makeDirectory(at: "Tutorial/Inbox/Archive", makePath: true)

// Watches the whole subtree, and only reports names and sizes. Names are relative to the watched folder.
let watcher = try await connection.watchDirectory(
    at: "Tutorial/Inbox",
    options: .recursive,
    filter: [.fileName, .directoryName, .size]
)

let listener = Task {
    for try await changes in watcher {
        for change in changes {
            print("\(change.action): \(change.name)")
        }
    }
    print("The watcher stopped")
}

let other = try await connection.fork()
defer { try? await other.disconnect() }

try await other.dumpToFile(Data("one".utf8), to: "Tutorial/Inbox/Archive/old.txt")
try await other.dumpToFile(Data("two".utf8), to: "Tutorial/Inbox/new.txt")

try await Task.sleep(for: .seconds(1))
watcher.cancel()
try await listener.value
