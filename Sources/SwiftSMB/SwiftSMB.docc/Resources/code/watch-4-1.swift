import Foundation
import SwiftSMB

let server = SMB.Server(host: "RASPBERRYPI.local")
let credentials = SMB.Credentials(user: "Anna", password: "1987")
let connection = try await SMB.connect(server: server, credentials: credentials, share: "Documents")
defer { try? await connection.disconnect() }

try await connection.makeDirectory(at: "Tutorial/Inbox/Archive", makePath: true)

let watcher = try await connection.watchDirectory(
    at: "Tutorial/Inbox",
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
    catch SMB.Error.ntStatus(.notifyEnumDir, _, _, _) {
        // Too much changed at once for the server to list it. Read the folder again, then start a new watcher.
        let entries = try await connection.listDirectory(at: "Tutorial/Inbox")
        print("Too many changes: rescanning \(entries.count) entries")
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

// Watchers end with their connection, and disconnecting stops them too. Clean up the folder.
try await connection.removeItem(at: "Tutorial")
