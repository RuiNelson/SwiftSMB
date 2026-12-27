import Foundation
import SwiftSMB

let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")
let connection = try await SMBClient(server, share: "Documents", credentials: credentials)
defer { try? await connection.close() }

try await connection.createDirectory(path: "Tutorial/Inbox", makePath: true)

let watcher = try await connection.watchDirectory(path: "Tutorial/Inbox")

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
defer { try? await other.close() }

try await other.dumpToFile(Data("one".utf8), path: "Tutorial/Inbox/one.txt")
try await other.rename(from: "Tutorial/Inbox/one.txt", to: "Tutorial/Inbox/uno.txt")
try await other.deleteFile(path: "Tutorial/Inbox/uno.txt")

try await Task.sleep(for: .seconds(1))
watcher.cancel()
try await listener.value
