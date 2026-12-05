# File Management

Create, copy, move, delete, compare, and inspect files and directories on an SMB share.

## Overview

These operations work on share-relative paths, with forward slashes and no leading `/`, and run through a single
``SMB/Connection``. For reading and writing the contents of a file, see <doc:UploadsAndDownloads> and
<doc:FileAndDirectoryHandles>.

All examples assume you already have an open ``SMB/Connection``:

```swift
let server = SMB.Server(host: "RASPBERRYPI.local")
let credentials = SMB.Credentials(user: "Anna", password: "1987")
let connection = try await SMB.connect(server: server, credentials: credentials, share: "Documents")
defer { try? await connection.disconnect() }
```

## Creating directories

``SMB/Connection/makeDirectory(at:makePath:)`` creates a single directory. Pass `makePath: true` to create any missing parent directories automatically:

```swift
// Creates "Anna" if needed, then "Inbox"
try await connection.makeDirectory(at: "Anna/Inbox", makePath: true)

// Creates just "Backups" (fails if the parent does not exist)
try await connection.makeDirectory(at: "Backups")
```

## Removing items

``SMB/Connection/removeItem(at:)`` removes a file, link, or directory. Directories are removed **recursively**:

```swift
// Remove a single file
try await connection.removeItem(at: "Anna/Inbox/old_report.pdf")

// Remove a directory and everything inside it
try await connection.removeItem(at: "Anna/Trash")
```

If you only want to remove an empty directory, use ``SMB/Connection/removeDirectory(at:)``:

```swift
try await connection.removeDirectory(at: "EmptyFolder")
```

Remove a single file or link with ``SMB/Connection/removeFile(at:)``:

```swift
try await connection.removeFile(at: "Anna/Inbox/old_report.pdf")
```

## Moving and renaming

``SMB/Connection/move(from:to:)`` moves or renames a share-relative path:

```swift
// Rename a file
try await connection.move(from: "draft.txt", to: "final.txt")

// Move a file into a different folder
try await connection.move(from: "draft.txt", to: "Archive/draft.txt")
```

## Copying files on the server

``SMB/Connection/copyFile(from:to:overwrite:)`` copies a file directly on the server without sending its data through the client.
This is especially efficient for large files. The server must support server-side copies.

```swift
// Duplicate a file within the same share
try await connection.copyFile(from: "Photos/vacation.jpg", to: "Photos/vacation_backup.jpg")

// Copy into a different folder
try await connection.copyFile(from: "draft.txt", to: "Archive/draft.txt")
```

The source file must exist and must not be a directory. If the destination file already exists, the call throws an
``SMB/Error`` whose cause is `remoteDestinationAlreadyExists` (its `posixCode` is `EEXIST`). If the copy fails partway,
the partially written destination is removed, so the call can simply be retried.

Pass `overwrite: true` to replace an existing destination. The server truncates it when the copy starts, so a copy that
fails or is stopped leaves the destination partially written and its previous contents lost. When that matters, copy to
a new path and then ``SMB/Connection/move(from:to:)`` it into place. Copying a file onto itself with `overwrite: true`
throws instead of emptying it.

### Progress and cancellation

A server-side copy runs in requests of up to the server's chunk limits (Samba allows 16 MiB per request). Pass a
progress closure to be called after each request, and once more when the copy has completed:

```swift
try await connection.copyFile(from: "Videos/trip.mov", to: "Backups/trip.mov") { copied, total, _, averageSpeed in
    print("\(copied) of \(total) bytes, \(Int(averageSpeed / 1_000_000)) MB/s")
    return true // return false to stop the copy
}
```

The closure has the same shape as the one `uploadFile` and `downloadFile` take, and it may be `async`. Returning `false`
stops the copy and the call returns normally; the destination is removed if the copy created it. Cancelling the task
stops the copy between requests and throws `CancellationError`, with the same cleanup.

A lost connection, or a `disconnect()` while the copy runs, can leave a partially written destination behind, since
nothing can reach the server to remove it.

## Comparing files

SMB has no command to hash a file on the server, so
``SMB/Connection/compareFiles(_:_:scan:maximumBlockSize:minimumCoverage:)`` compares two files on the share by reading
them block by block. ``SMB/Connection/compareFiles(local:remote:scan:maximumBlockSize:minimumCoverage:)`` compares a
local file with a remote one, for example to verify an upload or a download:

```swift
// Did the server-side copy succeed?
let same = try await connection.compareFiles("Photos/vacation.jpg", "Photos/vacation_backup.jpg")

// Did the upload arrive intact?
let uploaded = try await connection.compareFiles(local: localURL, remote: "Backups/archive.zip")
```

Both return `false` when the sizes differ, a block differs, or a path doesn't exist or isn't a regular file. Sizes are
compared first, so files of different sizes are never read.

The files are divided into equal blocks of at most `maximumBlockSize` bytes (1 MiB by default). To check large files
quickly, pass a `minimumCoverage` below `1.0`: the comparison stops once that fraction of the bytes matched, and `true`
then only vouches for the blocks it read. The default ``SMB/FileCompareScan/bisection`` order reads the first block, then
the last, then the middle of each remaining gap, so a partial comparison spreads evenly over the file and catches
truncated or interrupted copies first:

```swift
// Spot-check a quarter of a large video
let probablySame = try await connection.compareFiles(
    "Videos/holiday.mov",
    "Archive/holiday.mov",
    minimumCoverage: 0.25
)
```

## Setting access control

``SMB/Connection/setSecurityDescriptor(_:at:)`` updates the non-`nil` owner, group, and DACL components of a security
descriptor. This example grants Everyone full control:

```swift
let descriptor = SMB.SecurityDescriptor(
    discretionaryAccessControlList: SMB.AccessControlList(entries: [
        SMB.AccessControlEntry(
            kind: .allowed,
            accessMask: .genericAll,
            trustee: .everyone
        )
    ])
)

try await connection.setSecurityDescriptor(descriptor, at: "Shared/report.pdf")
```

An empty access-control list installs an empty DACL and therefore denies access; it does not leave the existing DACL
unchanged. The authenticated user must have permission to change the requested owner, group, or DACL fields.

## Checking whether a path exists

``SMB/Connection/itemExists(at:)`` tells you whether something is at a path and what kind of item it is:

```swift
let existence = try await connection.itemExists(at: "Anna/Inbox/report.pdf")

switch existence {
case .false:
    print("Nothing there")
case .file:
    print("It's a file")
case .directory:
    print("It's a directory")
case .link:
    print("It's a symbolic link")
case .other:
    print("It's something else")
}
```

## Reading metadata

``SMB/Connection/stat(at:)`` returns metadata for any path:

```swift
let info = try await connection.stat(at: "Anna/Inbox/report.pdf")

print("Size: \(info.size) bytes")
print("Modified: \(info.modificationTime)")
print("Created: \(info.birthTime)")

if info.type == .directory {
    print("It's a directory")
}
```

Timestamps, Windows attributes, and node types are covered in <doc:FileProperties>.

## Truncating a file

``SMB/Connection/truncateFile(at:toLength:)`` resizes a file by path:

```swift
// Empty a log file
try await connection.truncateFile(at: "app.log", toLength: 0)

// Shrink a file to 1024 bytes
try await connection.truncateFile(at: "data.bin", toLength: 1024)
```

To truncate a file you already have open, see <doc:FileAndDirectoryHandles#Truncating-a-file-handle>.

## Creating a symbolic link

``SMB/Connection/makeLink(at:pointingTo:isDirectory:isAbsolute:)`` creates a symbolic link at the given path:

```swift
try await connection.makeLink(at: "shortcuts/projects", pointingTo: "shared/projects")
```

Windows symbolic links are typed, so a link to a directory has to be created as one. By default the target is looked
up for you: a relative target is resolved against the directory that holds the link, an absolute one against the share
root, and a target that cannot be found is treated as a file. Servers that cannot store directory links, such as Samba,
get a file link for a directory target instead. Pass `isDirectory: true` or `false` to skip the lookup; an explicit
`true` is never retried and fails on servers that cannot store directory links, without leaving an empty directory
behind.

A target that starts with a drive letter or a path separator is taken as absolute on the server; pass
`isAbsolute: true` to force that for any other target. Windows servers normally only let administrators create
symbolic links.

## Creating a hard link

``SMB/Connection/makeHardLink(at:pointingTo:)`` creates another directory entry for an existing file on the same
share:

```swift
try await connection.makeHardLink(at: "Archive/report-copy.pdf", pointingTo: "Anna/Inbox/report.pdf")
```

## Reading a symbolic link

``SMB/Connection/readLink(at:bufferSize:)`` returns the target of a symbolic link:

```swift
let target = try await connection.readLink(at: "shortcuts/projects")
print("Points to: \(target)")
```

## Filesystem statistics

``SMB/Connection/statFilesystem(at:)`` reports space information for the share:

```swift
let fs = try await connection.statFilesystem()

let totalBytes = UInt64(fs.blockSize) * fs.blocks

print("Total:      \(totalBytes) bytes")
print("Free:       \(fs.freeBytes) bytes")
print("Available:  \(fs.availableBytes) bytes")
print("Max filename length: \(fs.maximumNameLength)")
```
