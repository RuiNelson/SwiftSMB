import Foundation
import SwiftSMB

let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")
let connection = try await SMBClient(server, share: "Documents", credentials: credentials)
defer { try? await connection.close() }

try await connection.createDirectory(path: "Tutorial/Inbox/Archive", makePath: true)

// Watches the whole subtree, and only reports names and sizes. Names are relative to the watched folder.
let watcher = try await connection.watchDirectory(
    path: "Tutorial/Inbox",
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
defer { try? await other.close() }

try await other.dumpToFile(Data("one".utf8), path: "Tutorial/Inbox/Archive/old.txt")
try await other.dumpToFile(Data("two".utf8), path: "Tutorial/Inbox/new.txt")

try await Task.sleep(for: .seconds(1))
watcher.cancel()
try await listener.value
