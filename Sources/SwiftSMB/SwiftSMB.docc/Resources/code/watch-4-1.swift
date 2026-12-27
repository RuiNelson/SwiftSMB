import Foundation
import SwiftSMB

let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")
let connection = try await SMBClient(server, share: "Documents", credentials: credentials)
defer { try? await connection.close() }

try await connection.createDirectory(path: "Tutorial/Inbox/Archive", makePath: true)

let watcher = try await connection.watchDirectory(
    path: "Tutorial/Inbox",
    options: .recursive,
    filter: [.fileName, .directoryName, .size]
)

let listener = Task {
    do {
        for try await changes in watcher {
            for change in changes {
                print("\(change.action): \(change.name)")
            }
        }
    }
    catch SMBError.ntStatus(.notifyEnumDir, _, _, _) {
        // Too much changed at once for the server to list it. Read the folder again, then start a new watcher.
        let entries = try await connection.listDirectory(path: "Tutorial/Inbox")
        print("Too many changes: rescanning \(entries.count) entries")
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

// Watchers end with their connection, and disconnecting stops them too. Clean up the folder.
try await connection.delete(path: "Tutorial")
