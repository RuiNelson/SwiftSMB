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

// Renames a file, or moves it to another folder, in one request.
try await connection.move(from: "Tutorial/Notes/todo-copy.txt", to: "Tutorial/todo.bak")

// SMB servers list "." and ".." in every folder below the root of the share. Skip them.
for entry in try await connection.listDirectory(at: "Tutorial") where entry.name != "." && entry.name != ".." {
    print(entry.name)
}

let info = try await connection.stat(at: "Tutorial/Notes/todo.txt")
print("\(info.size) bytes, last written \(info.modificationTime)")

// Changes the attributes you name and keeps the others.
try await connection.changeAttributes(at: "Tutorial/Notes/todo.txt") { attributes in
    attributes.union(.hidden)
}

try await print(connection.attributes(at: "Tutorial/Notes/todo.txt").contains(.hidden))

// A handle gives you control over where, and how much, you read and write.
let file = try await connection.openFile(
    at: "Tutorial/log.txt",
    accessMode: .readWrite,
    options: [.create, .truncate]
)
defer { try? await file.close() }

try await file.write(Data("Hello, SMB!\n".utf8))

// The handle keeps a current offset, which writing has moved to the end. Go back to the start to read.
try await file.seek(offset: 0, from: .start)
let contents = try await file.read()
print(String(decoding: contents, as: UTF8.self), terminator: "")

// Positional reads and writes neither use nor move the current offset, so tasks can share one handle.
try await file.write(Data("(edited)".utf8), atOffset: 12)

async let head = file.read(upTo: 5, atOffset: 0)
async let tail = file.read(upTo: 8, atOffset: 12)
let (first, second) = try await (head, tail)
print(String(decoding: first, as: UTF8.self), String(decoding: second, as: UTF8.self))

// Cut the file back to the first 12 bytes, then flush what was written to the server's storage.
try await file.truncate(toLength: 12)
try await file.sync()
try await print("log.txt is now \(file.stat().size) bytes")

// A directory handle streams the entries of a folder, one at a time.
let directory = try await connection.openDirectory(at: "Tutorial")
defer { await directory.close() }

while let entry = try await directory.readNext() {
    print("\(entry.name) – \(entry.stat.type)")
}

// Bookmark a position, read on, and come back to it.
try await directory.rewind()
let mark = try await directory.tell()
_ = try await directory.readNext()
try await directory.seek(to: mark)

// Or stop at the first entry that matches.
try await directory.rewind()
let hasLog = try await directory.contains { $0.name == "log.txt" }
print("Has log.txt: \(hasLog)")

// Handles that are still open keep the server from removing what they point to, so close them first.
try await file.close()
await directory.close()

// Removes a folder and everything in it.
try await connection.removeItem(at: "Tutorial")
try await print(connection.itemExists(at: "Tutorial") == .false)
