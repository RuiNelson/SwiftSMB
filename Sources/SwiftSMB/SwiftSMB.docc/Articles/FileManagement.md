# File Management

Create, copy, move, delete, compare, and inspect files and directories on an SMB share.

## Overview

These operations work on share-relative paths, with forward slashes and no leading `/`, and run through a single
``SMBClient``. For reading and writing the contents of a file, see <doc:UploadsAndDownloads> and
<doc:FileAndDirectoryHandles>.

All examples assume you already have an open ``SMBClient``:

```swift
let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")
let connection = try await SMBClient(server, share: "Documents", credentials: credentials)
defer { try? await connection.close() }
```

## Creating directories

``SMBClient/createDirectory(path:makePath:)`` creates a single directory. Pass `makePath: true` to create any missing parent directories automatically. Creating a directory that already exists succeeds without error; if a file or link already exists at the target, or something other than a directory or a link to one along the path, it throws ``SMBFileTransferErrors/remotePathIsAFile(path:)``:

```swift
// Creates "Anna" if needed, then "Inbox"
try await connection.createDirectory(path: "Anna/Inbox", makePath: true)

// Creates just "Backups" (fails if the parent does not exist)
try await connection.createDirectory(path: "Backups")
```

## Listing directories

``SMBClient/listDirectory(path:recursive:followLinks:)`` returns the entries inside a directory, excluding `.` and `..`.
Pass `recursive: true` to walk subdirectories depth-first. Symbolic links are listed, and the directories they lead to
only entered with `followLinks: true`. Each ``SMBDirectory/Entry`` carries both its `name` and its
share-relative `path`:

```swift
let entries = try await connection.listDirectory(path: "Anna/Inbox")
let allEntries = try await connection.listDirectory(path: "Anna", recursive: true)
```

``SMBClient/listDirectory(path:matching:)`` returns only the entries whose names match a pattern, where `*` stands for
any characters and `?` for exactly one. The server picks them, so this saves most of the time in a large directory:

```swift
let reports = try await connection.listDirectory(path: "Anna/Inbox", matching: "*.pdf")
```

To go through a large directory without waiting for all of it, open it with
``SMBClient/openDirectory(path:matching:)``; see <doc:FileAndDirectoryHandles#Reading-directory-entries>.

## Deleting items

``SMBClient/delete(path:)`` deletes a file, link, or directory. Directories are deleted **recursively**, and a path that does not exist succeeds without error:

```swift
// Delete a single file
try await connection.delete(path: "Anna/Inbox/old_report.pdf")

// Delete a directory and everything inside it
try await connection.delete(path: "Anna/Trash")
```

If you only want to delete an empty directory, use ``SMBClient/deleteDirectory(path:)``:

```swift
try await connection.deleteDirectory(path: "EmptyFolder")
```

Delete a single file or link with ``SMBClient/deleteFile(path:)``:

```swift
try await connection.deleteFile(path: "Anna/Inbox/old_report.pdf")
```

## Renaming and moving

``SMBClient/rename(from:to:overwrite:)`` moves or renames a share-relative path:

```swift
// Rename a file
try await connection.rename(from: "draft.txt", to: "final.txt")

// Move a file into a different folder
try await connection.rename(from: "draft.txt", to: "Archive/draft.txt")
```

An item that already exists at the new path makes the call throw ``SMBStatus/objectNameCollision``. Pass
`overwrite: true` to replace a file there:

```swift
try await connection.rename(from: "settings.new.json", to: "settings.json", overwrite: true)
```

The server replaces the file in one step, so other clients find either the old file or the new one, and never a partial
one. Samba can still, rarely, answer a client that opens the file at that very moment with
``SMBStatus/objectNameNotFound``; trying again finds the new file. The server refuses to replace a directory, or a file
that is open in any client; the call then throws, usually ``SMBStatus/accessDenied``, and leaves both files as they
were.

## Copying files on the server

``SMBClient/copyFile(from:to:overwrite:)`` copies a file directly on the server without sending its data through the client.
This is especially efficient for large files. The server must support server-side copies.

```swift
// Duplicate a file within the same share
try await connection.copyFile(from: "Photos/vacation.jpg", to: "Photos/vacation_backup.jpg")

// Copy into a different folder
try await connection.copyFile(from: "draft.txt", to: "Archive/draft.txt")
```

The source file must exist and must not be a directory. If the destination file already exists, the call throws
``SMBFileTransferErrors/remoteFileAlreadyExists(path:)`` (and ``SMBFileTransferErrors/remotePathIsADirectory(path:)``
when the source or destination is a directory). If the copy fails partway,
the partially written destination is removed, so the call can simply be retried.

Pass `overwrite: true` to replace an existing destination. The server truncates it when the copy starts, so a copy that
fails or is stopped leaves the destination partially written and its previous contents lost. When that matters, copy to
a new path and then move it into place with ``SMBClient/rename(from:to:overwrite:)``. Copying a file onto itself with `overwrite: true`
throws instead of emptying it.

### Progress and cancellation

A server-side copy runs in requests of up to the server's chunk limits (Samba allows 16 MiB per request). Pass a
progress closure to be called after each request:

```swift
try await connection.copyFile(from: "Videos/trip.mov", to: "Backups/trip.mov") { copied, total, requestSize, elapsed in
    print("\(copied) of \(total) bytes, \(Int(Double(requestSize) / elapsed / 1_000_000)) MB/s")
    return true // Return false to stop the copy.
}
```

The closure is an ``SMBClient/TransferProgress``, like the one uploads and downloads take, and it may be `async`.
Returning `false` stops the copy, which throws ``SMBFileTransferErrors/transferCancelled``; the destination is removed
if the copy created it. Cancelling the task
stops the copy between requests and throws `CancellationError`, with the same cleanup.

A lost connection, or a `close()` while the copy runs, can leave a partially written destination behind, since
nothing can reach the server to remove it.

## Comparing files

SMB has no command to hash a file on the server, so
``SMBClient/compareFiles(_:_:scan:maximumBlockSize:minimumCoverage:)`` compares two files on the share by reading
them block by block. ``SMBClient/compareFiles(local:remote:scan:maximumBlockSize:minimumCoverage:)`` compares a
local file with a remote one, for example to verify an upload or a download:

```swift
// Did the server-side copy succeed?
let same = try await connection.compareFiles("Photos/vacation.jpg", "Photos/vacation_backup.jpg")

// Did the upload arrive intact?
let uploaded = try await connection.compareFiles(local: localURL, remote: "Backups/archive.zip")
```

With a [cache](<doc:BlockLevelCache>) attached, the comparison reads through it, and the cache keeps what is uploaded. To
check what the server has, compare from a client without a cache.

Both return `false` when the sizes differ, a block differs, or a path doesn't exist or isn't a regular file. Sizes are
compared first, so files of different sizes are never read.

The files are divided into equal blocks of at most `maximumBlockSize` bytes (1 MiB by default). To check large files
quickly, pass a `minimumCoverage` below `1.0`: the comparison stops once that fraction of the bytes matched, and `true`
then only vouches for the blocks it read. The default ``SMBClient/FileCompareScan/bisection`` order reads the first
block, then the last, then the middle of each remaining gap, so a partial comparison spreads evenly over the file and
catches truncated or interrupted copies first:

```swift
// Spot-check a quarter of a large video
let probablySame = try await connection.compareFiles(
    "Videos/holiday.mov",
    "Archive/holiday.mov",
    minimumCoverage: 0.25
)
```

## Reading and setting access control

``SMBClient/securityDescriptor(path:)`` returns the owner, the group, and the access-control list (DACL) of a file or
directory:

```swift
let descriptor = try await connection.securityDescriptor(path: "Shared/report.pdf")
for entry in descriptor.discretionaryAccessControlList?.entries ?? [] where entry.kind == .allowed {
    print("\(entry.trustee) can write: \(entry.accessMask.contains(.writeData))")
}
```

``SMBClient/setSecurityDescriptor(_:path:)`` updates the non-`nil` owner, group, and DACL components of a security
descriptor. This example grants Everyone full control:

```swift
let descriptor = SMBSecurityDescriptor(
    discretionaryAccessControlList: SMBSecurityDescriptor.AccessControlList(entries: [
        SMBSecurityDescriptor.AccessControlEntry(
            kind: .allowed,
            accessMask: .genericAll,
            trustee: .everyone
        )
    ])
)

try await connection.setSecurityDescriptor(descriptor, path: "Shared/report.pdf")
```

To change a list instead of replacing it, start from the one the item has. Keep what it says about inheritance: a list
that is ``SMBSecurityDescriptor/AccessControlList/isProtected`` stays apart from the parent directory's.

```swift
let path = "Shared/report.pdf"
if let list = try await connection.securityDescriptor(path: path).discretionaryAccessControlList {
    let readers = SMBSecurityDescriptor.AccessControlEntry(
        kind: .allowed,
        accessMask: [.readData, .readAttributes, .readControl],
        trustee: .everyone
    )
    // Windows wants the entries of the item itself before the ones it inherited.
    let firstInherited = list.entries.firstIndex { $0.flags.contains(.inherited) } ?? list.entries.endIndex
    var entries = list.entries
    entries.insert(readers, at: firstInherited)

    let extended = SMBSecurityDescriptor.AccessControlList(
        revision: list.revision,
        entries: entries,
        isProtected: list.isProtected,
        isAutoInherited: list.isAutoInherited
    )
    try await connection.setSecurityDescriptor(
        SMBSecurityDescriptor(discretionaryAccessControlList: extended),
        path: path
    )
}
```

An empty access-control list installs an empty DACL and therefore denies access; it does not leave the existing DACL
unchanged. The authenticated user must have permission to change the requested owner, group, or DACL fields.

### Checking what the user may do

A list speaks of users and groups, so it does not say by itself what the user you connected as may do.
``SMBClient/accessRights(path:)`` has the server work that out:

```swift
let rights = try await connection.accessRights(path: "Shared/report.pdf")
if rights.contains(.writeData) {
    print("Anna can change the report")
}
```

## Checking whether a path exists and reading metadata

``SMBClient/stat(path:)`` returns ``SMBStat`` for an existing item, or `nil` when nothing exists at the path:

```swift
if let info = try await connection.stat(path: "Anna/Inbox/report.pdf") {
    print("Size: \(info.size) bytes")
    print("Modified: \(info.modificationTime)")
    print("Created: \(info.creationTime)")

    switch info.type {
    case .file:
        print("It's a file")
    case .directory:
        print("It's a directory")
    case .link:
        print("It's a symbolic link")
    default:
        print("It's something else")
    }
}
else {
    print("Nothing there")
}
```

Use ``SMBClient/statFile(path:)`` or ``SMBClient/statDirectory(path:)`` when you only care about a regular file or a
directory (each returns `nil` when the path is missing or has another type).

Timestamps, Windows attributes, and node types are covered in <doc:FileProperties>.

Servers usually find an item whatever the case of its path. ``SMBClient/canonicalPath(path:)`` returns the path as the
server stores it, for example to show it, or to compare it with others:

```swift
let path = try await connection.canonicalPath(path: "ANNA/INBOX") // "Anna/Inbox"
```

Not every server can tell: one that cannot makes the call throw ``SMBStatus/notSupported``.

## Reading earlier versions of a share

Many servers take snapshots of a share, which Windows calls previous versions. ``SMBClient/snapshots()`` returns the
ones the server keeps, the newest first, and ``SMBClient/fork(at:)`` opens a connection that reads one of them. Bring
back a file that was deleted or changed by writing it to the share again:

```swift
let snapshots = try await connection.snapshots()
if let snapshot = snapshots.first {
    print("The share as it was on \(snapshot.date)")

    let past = try await connection.fork(at: snapshot)
    defer { try? await past.close() }

    for entry in try await past.listDirectory(path: "Anna/Inbox") {
        print(entry.name)
    }
    let report = try await past.loadFile(path: "Anna/Inbox/report.pdf")
    try await connection.dumpToFile(report, path: "Anna/Inbox/report (restored).pdf")
}
```

A snapshot cannot be changed: writing, renaming, or deleting through such a connection throws
``SMBError/InvalidArgumentReason/snapshotCannotChange``, and leaves the share as it is.

## Truncating a file

``SMBClient/truncateFile(path:toSize:)`` resizes a file by path:

```swift
// Empty a log file
try await connection.truncateFile(path: "app.log", toSize: 0)

// Shrink a file to 1024 bytes
try await connection.truncateFile(path: "data.bin", toSize: 1024)
```

To truncate a file you already have open, see <doc:FileAndDirectoryHandles#Truncating-a-file-handle>.

## Creating a symbolic link

``SMBClient/createSymLink(path:destination:isDirectory:isAbsolute:)`` creates a symbolic link at the given path:

```swift
try await connection.createSymLink(path: "shortcuts/projects", destination: "shared/projects")
```

Windows symbolic links are typed, so a link to a directory has to be created as one. By default the target is looked
up for you: a relative target is resolved against the directory that holds the link, an absolute one against the share
root, and a target that cannot be found is treated as a file. Servers that cannot store directory links, such as Samba,
get a file link for a directory target instead. Pass `isDirectory: true` or `false` to skip the lookup; an explicit
`true` is never retried and fails on servers that cannot store directory links, without leaving an empty directory
behind.

A `..` in the target leads out of the directory that a link before it leads to, also when that link is in the path of
the new one. Servers that follow links themselves, as Samba does by default, tell where that is only over SMB 3.1.1:
with an older version, pass `isDirectory` for such a target.

A target that starts with a drive letter or a path separator is taken as absolute on the server; pass
`isAbsolute: true` to force that for any other target. Windows servers normally only let administrators create
symbolic links.

## Creating a hard link

``SMBClient/createHardLink(path:existingPath:)`` creates another directory entry for an existing file on the same
share:

```swift
try await connection.createHardLink(path: "Archive/report-copy.pdf", existingPath: "Anna/Inbox/report.pdf")
```

## Reading a symbolic link

``SMBClient/followLink(path:bufferSize:)`` returns the target of a symbolic link:

```swift
let target = try await connection.followLink(path: "shortcuts/projects")
print("Points to: \(target)")
```

## Filesystem statistics

``SMBClient/filesystemStat(path:)`` reports the capacity of the filesystem that holds a path, and what the server says
about it:

```swift
let fs = try await connection.filesystemStat()

print("Total:      \(fs.totalBytes) bytes")
print("Free:       \(fs.freeBytes) bytes")
print("Available:  \(fs.availableBytes) bytes")
print("Volume:     \(fs.volumeName ?? "unnamed")")
print("Filesystem: \(fs.filesystemName ?? "unknown")")
print("Max filename length: \(fs.maximumNameLength)")

if fs.flags.contains(.sparseFiles) {
    print("Files can be sparse")
}
```

``SMBFilesystemStat/availableBytes`` is what the current user may still write, which a quota can make lower than
``SMBFilesystemStat/freeBytes``. A server can refuse to report the volume, the filesystem, or its flags: the names are
then `nil`, the flags empty, and ``SMBFilesystemStat/filesystemID`` and ``SMBFilesystemStat/maximumNameLength`` `0`.

Don't take ``SMBFilesystemStat/filesystemName`` as proof of the filesystem that holds the share: Samba reports `NTFS`
whatever it is, unless its `fstype` option says otherwise.
