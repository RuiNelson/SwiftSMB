import Foundation
import SwiftSMB

let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")
let connection = try await SMBClient(server, share: "Documents", credentials: credentials)
defer { try? await connection.close() }

// Creates "Tutorial" and, inside it, "Notes". Without `makePath: true` a missing parent folder is an error.
try await connection.createDirectory(path: "Tutorial/Notes", makePath: true)

switch try await connection.itemExists(path: "Tutorial/Notes") {
case .directory:
    print("Notes is a folder")
case .false:
    print("There is nothing at that path")
default:
    print("Notes is something else")
}

// Writes a whole value from memory to a path, creating the file or replacing its content.
try await connection.dumpToFile(Data("Remember the milk.\n".utf8), path: "Tutorial/Notes/todo.txt")

// Reads a whole file into memory.
let todo = try await connection.loadFile(path: "Tutorial/Notes/todo.txt")
print(String(decoding: todo, as: UTF8.self), terminator: "")

// The server copies the file by itself: no bytes travel through this computer.
try await connection.copyFile(from: "Tutorial/Notes/todo.txt", to: "Tutorial/Notes/todo-copy.txt")

// There is no hash on SMB, so the comparison reads both files, block by block.
let identical = try await connection.compareFiles("Tutorial/Notes/todo.txt", "Tutorial/Notes/todo-copy.txt")
print("The copy is identical: \(identical)")

// Renames a file, or moves it to another folder, in one request.
try await connection.rename(from: "Tutorial/Notes/todo-copy.txt", to: "Tutorial/todo.bak")

// SMB servers list "." and ".." in every folder below the root of the share. Skip them.
for entry in try await connection.listDirectory(path: "Tutorial") where entry.name != "." && entry.name != ".." {
    print(entry.name)
}

let info = try await connection.stat(path: "Tutorial/Notes/todo.txt")
print("\(info.size) bytes, last written \(info.modificationTime)")

// Changes the attributes you name and keeps the others.
try await connection.changeAttributes(path: "Tutorial/Notes/todo.txt") { attributes in
    attributes.union(.hidden)
}

try await print(connection.attributes(path: "Tutorial/Notes/todo.txt").contains(.hidden))

// A handle gives you control over where, and how much, you read and write.
let file = try await connection.openFile([.read, .write, .create, .truncate], path: "Tutorial/log.txt")
defer { try? await file.close() }

try await file.write(Data("Hello, SMB!\n".utf8))

// The handle keeps a current offset, which writing has moved to the end. Go back to the start to read.
try await file.seek(offset: 0, from: .start)
let contents = try await file.readAll()
print(String(decoding: contents, as: UTF8.self), terminator: "")
