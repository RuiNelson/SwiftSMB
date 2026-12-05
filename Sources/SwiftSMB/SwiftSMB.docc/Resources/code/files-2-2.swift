import Foundation
import SwiftSMB

let server = SMB.Server(host: "RASPBERRYPI.local")
let credentials = SMB.Credentials(user: "Anna", password: "1987")
let connection = try await SMB.connect(server: server, credentials: credentials, share: "Documents")
defer { try? await connection.disconnect() }

// Creates "Tutorial" and, inside it, "Notes". Without `makePath: true` a missing parent folder is an error.
try await connection.makeDirectory(at: "Tutorial/Notes", makePath: true)

switch try await connection.itemExists(at: "Tutorial/Notes") {
case .directory:
    print("Notes is a folder")
case .false:
    print("There is nothing at that path")
default:
    print("Notes is something else")
}

// Writes a whole value from memory to a path, creating the file or replacing its content.
try await connection.dumpToFile(Data("Remember the milk.\n".utf8), to: "Tutorial/Notes/todo.txt")

// Reads a whole file into memory.
let todo = try await connection.loadFile(at: "Tutorial/Notes/todo.txt")
print(String(decoding: todo, as: UTF8.self), terminator: "")

// The server copies the file by itself: no bytes travel through this computer.
try await connection.copyFile(from: "Tutorial/Notes/todo.txt", to: "Tutorial/Notes/todo-copy.txt")

// There is no hash on SMB, so the comparison reads both files, block by block.
let identical = try await connection.compareFiles("Tutorial/Notes/todo.txt", "Tutorial/Notes/todo-copy.txt")
print("The copy is identical: \(identical)")
