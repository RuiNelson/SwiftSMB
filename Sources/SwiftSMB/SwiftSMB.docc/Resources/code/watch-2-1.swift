import Foundation
import SwiftSMB

let server = SMB.Server(host: "RASPBERRYPI.local")
let credentials = SMB.Credentials(user: "Anna", password: "1987")
let connection = try await SMB.connect(server: server, credentials: credentials, share: "Documents")
defer { try? await connection.disconnect() }

try await connection.makeDirectory(at: "Tutorial/Inbox", makePath: true)

let watcher = try await connection.watchDirectory(at: "Tutorial/Inbox")

let listener = Task {
    for try await changes in watcher {
        for change in changes {
            switch change.action {
            case .added:
                print("Added: \(change.name)")
            case .removed:
                print("Removed: \(change.name)")
            case .modified:
                print("Modified: \(change.name)")
            case .renamedOldName:
                print("Renamed from: \(change.name)")
            case .renamedNewName:
                print("Renamed to: \(change.name)")
            default:
                print("Something else happened to: \(change.name)")
            }
        }
    }
    print("The watcher stopped")
}

let other = try await connection.fork()
defer { try? await other.disconnect() }

try await other.dumpToFile(Data("one".utf8), to: "Tutorial/Inbox/one.txt")
try await other.move(from: "Tutorial/Inbox/one.txt", to: "Tutorial/Inbox/uno.txt")
try await other.removeFile(at: "Tutorial/Inbox/uno.txt")

try await Task.sleep(for: .seconds(1))
watcher.cancel()
try await listener.value
