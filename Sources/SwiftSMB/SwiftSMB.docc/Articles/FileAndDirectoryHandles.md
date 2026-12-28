# Working with File and Directory Handles

Use ``SMBFile`` and ``SMBDirectory`` for streaming, random access, byte-range locks, and oplocks.

## Overview

Handles are the low-level layer under the convenience methods. Reach for them when you need streaming, random access,
or fine-grained control over reads and writes. Connecting, configuring, and disconnecting are covered in
<doc:Connections>.

All examples assume you already have an open ``SMBClient``:

```swift
let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")
let connection = try await SMBClient(server, share: "Documents", credentials: credentials)
defer { try? await connection.close() }
```

## Opening a file handle

``SMBClient/openFile(_:path:stream:sharing:opLock:)`` returns an ``SMBFile`` handle:

```swift
let file = try await connection.openFile([.read], path: "Anna/Inbox/report.pdf")
defer { try? await file.close() }
```

### Open flags

Combine flags from ``SMBFile/OpenFlags``. They must include `.read`, `.write`, or both:

- `.read` — open for reading
- `.write` — open for writing
- `.create` — create the file if it does not exist
- `.exclusive` — fail if the file already exists
- `.truncate` — truncate the file on open
- `.append` — append writes to the end
- `.synchronous` — open in synchronous mode

```swift
let file = try await connection.openFile([.read, .write, .create, .append], path: "Anna/Inbox/log.txt")
```

Append refreshes the file's length before each write. If multiple connections append to the same file, coordinate
their writes with an exclusive file lock to prevent them from choosing the same offset. Append does not acquire locks
automatically.

### Sharing an open file

While a file is open, others may read and write it, but not rename or delete it. Pass another ``SMBFile/Sharing`` to
change what they may do. For example, let them rename or delete a file that you only read:

```swift
let file = try await connection.openFile(.read, path: "report.pdf", sharing: [.read, .write, .delete])
```

Or keep everyone else out while you rewrite it:

```swift
let file = try await connection.openFile([.read, .write], path: "report.pdf", sharing: [])
```

An open that conflicts with another one fails with ``SMBStatus/sharingViolation``, whichever of the two came first.

## Opening a named stream

File systems such as NTFS keep named streams beside the contents of a file. ``SMBClient/streams(path:)`` lists them, and
the `stream` parameter opens one, which then reads and writes like a file:

```swift
for stream in try await connection.streams(path: "report.pdf") {
    print("\(stream.name): \(stream.size) bytes")
}

let note = try await connection.openFile([.write, .create], path: "report.pdf", stream: "note")
try await note.write(Data("Ask Anna about page 3".utf8))
try await note.close()
```

Check ``SMBFilesystemStat/Flags/namedStreams`` in ``SMBClient/filesystemStat(path:)`` to know whether a share has them.

## Reading from a file handle

Read from the current offset until end of file (`nil` when already at the end):

```swift
let file = try await connection.openFile([.read], path: "report.pdf")
defer { try? await file.close() }

let data = try await file.readAll() ?? Data()
```

Read in chunks until end of file (`read(upTo:)` returns `nil` at EOF):

```swift
while let chunk = try await file.read(upTo: 65536) {
    process(chunk)
}
```

Read at an explicit offset using `seek` first:

```swift
let info = try await file.stat
try await file.seek(offset: 0, from: .start)
let header = try await file.read(upTo: 1024)
try await file.seek(offset: info.size - 1024, from: .start)
let footer = try await file.read(upTo: 1024)
```

Or pass the offset to ``SMBFile/pread(upTo:at:blockSize:)``, which neither uses nor moves the current offset. Concurrent tasks can
read different ranges of the same handle this way without coordinating seeks:

```swift
let info = try await file.stat
async let header = file.pread(upTo: 1024, at: 0)
async let footer = file.pread(upTo: 1024, at: info.size - 1024)
let (first, last) = try await (header, footer)
```

The result is shorter than `upTo` when the end of the file is reached, and `nil` when the offset is at or past it.

## Writing to a file handle

Write all data:

```swift
let file = try await connection.openFile([.write, .create, .truncate], path: "output.bin")
defer { try? await file.close() }

try await file.write(largeData)
```

Write at a specific offset using `seek`:

```swift
try await file.seek(offset: 4096, from: .start)
try await file.write(data)
```

Or pass the offset to ``SMBFile/pwrite(_:at:blockSize:)``, which, like `pread`, neither uses nor moves the current
offset. Writing past the end of the file extends it, and the gap reads back as zeros on Windows and Samba servers:

```swift
try await file.pwrite(data, at: 4096)
```

## Seeking

``SMBFile/seek(offset:from:)`` moves the current file offset:

```swift
// Seek to the beginning
try await file.seek(offset: 0, from: .start)

// Skip ahead 1024 bytes
try await file.seek(offset: 1024, from: .current)

// Seek to the end
try await file.seek(offset: 0, from: .end)
```

The method returns the new absolute offset. The offset you pass is a ``FileOffset``, which has no sign: it moves forward
from `.start`, `.current`, or `.end`. To go back, compute the position and seek to it from the start:

```swift
// Go back 512 bytes
let position = try await file.seek(offset: 0, from: .current)
try await file.seek(offset: position - 512, from: .start)
```

## File metadata from a handle

```swift
let info = try await file.stat
print("Size: \(info.size)")
print("Modified: \(info.modificationTime)")
```

## Truncating a file handle

```swift
try await file.truncate(toSize: 1024)
```

## Working with sparse files

A sparse file takes no space on the server for the parts that were never written, or that ``SMBFile/zero(_:)`` cleared.
They read as zeros. Mark a file as sparse before writing it with gaps:

```swift
let disk = try await connection.openFile([.read, .write, .create], path: "disk.img")
try await disk.setSparse(true)
try await disk.truncate(toSize: 64 << 30)
try await disk.pwrite(Data("boot".utf8), at: 0)

// Give the space of a part that is no longer needed back.
try await disk.zero(1 << 20 ..< 2 << 20)
```

``SMBFile/allocatedRanges(in:)`` returns the parts that do take space, so that a copy can skip the others:

```swift
for range in try await disk.allocatedRanges() {
    print("\(range.count) bytes at \(range.lowerBound)")
}
```

Check ``SMBFilesystemStat/Flags/sparseFiles`` to know whether a share has sparse files. A file that isn't sparse can be
cleared too, but the range may go on taking space.

## Flushing writes

```swift
try await file.fsync()
```

## Opening a directory handle

``SMBClient/openDirectory(path:matching:)`` returns an ``SMBDirectory`` handle:

```swift
let directory = try await connection.openDirectory(path: "Anna/Inbox")
defer { await directory.close() }
```

Pass a pattern to have the server leave out the names that don't match it:

```swift
let reports = try await connection.openDirectory(path: "Anna/Inbox", matching: "*.pdf")
```

## Reading directory entries

``SMBDirectory`` conforms to `AsyncSequence`, so you can iterate it directly:

```swift
for try await entry in directory {
    print("\(entry.name) — \(entry.stat.size) bytes")
}
```

The entries come from the server in parts, as you get to them, so the first ones of a large directory don't wait for the
last. A file that is created or deleted meanwhile may be among them or not.

Or call ``SMBDirectory/readNext()`` one entry at a time, or ``SMBDirectory/readAll()`` to read all remaining entries at once:

```swift
let entries = try await directory.readAll()
```

Or check whether any of the remaining entries matches a predicate, which may throw and use `await`:

```swift
let hasPDF = try await directory.contains { $0.name.hasSuffix(".pdf") }

// `catalog` is an actor that knows which files were already backed up.
let hasNewFile = try await directory.contains { entry in
    await !catalog.contains(entry.name)
}
```

`contains(where:)` stops at the first match, so the stream continues after that entry, or is exhausted when nothing
matches. Rewind or seek to read the entries again.

## Directory stream positioning

You can bookmark a position and return to it later:

```swift
let mark = try await directory.tell()

// Read some entries...
_ = try await directory.readNext()
_ = try await directory.readNext()

// Go back
try await directory.seek(to: mark)
```

Rewind to the beginning:

```swift
try await directory.rewind()
```

## Closing handles

Close a file handle when you are done:

```swift
try await file.close()
```

Close a directory handle:

```swift
await directory.close()
```

Both handles close automatically when they go out of scope, but explicit close is recommended in tight loops or when you open many handles.

## Locking a file handle

Acquire an exclusive (write) lock on the entire file:

```swift
let file = try await connection.openFile([.read, .write], path: "Anna/Inbox/draft.txt")
defer { try? await file.close() }

try await file.lock(.exclusive, nonBlocking: false)
// ... perform exclusive writes ...
try await file.unlock()
```

Acquire a shared (read) lock that allows concurrent readers:

```swift
let file = try await connection.openFile([.read], path: "report.pdf")
defer { try? await file.close() }

try await file.lock(.shared, nonBlocking: false)
let data = try await file.readAll()
try await file.unlock()
```

Set `nonBlocking` to `true` to fail immediately when the lock conflicts with an existing one, instead of waiting:

```swift
try await file.lock(.exclusive, nonBlocking: true)
```

A blocking lock waits until the conflicting lock is released, and other operations on the same connection wait behind
it. To stop waiting, cancel the task that requested the lock. The server withdraws the request, so the lock is never
granted later, and `lock` throws `CancellationError`:

```swift
let lockTask = Task {
    try await file.lock(.exclusive, nonBlocking: false)
}
// ...
lockTask.cancel()
```

The connection's command timeout and disconnecting also withdraw a waiting lock.

A keep-alive changes how long a blocking lock waits. While ``SMBClient/startKeepAlive(_:)`` runs on a connection
that had no command timeout, it imposes one (1 second by default), so a lock that would otherwise wait indefinitely
fails with ``SMBStatus/ioTimeout`` after about a second. To wait for locks on a connection with a keep-alive, set a
command timeout of your own, finite and long enough, before starting the keep-alive (with
``SMBConfiguration/timeout`` or ``SMBClient/timeout``), or use non-blocking locks.

Lock a specific byte range instead of the entire file:

```swift
try await file.lock(.exclusive, nonBlocking: false, range: 1024..<2048)
// ... work within the locked range ...
try await file.unlock(range: 1024..<2048)
```

The range is a `Range<FileOffset>` (``FileOffset`` is a `UInt64`, the type of every file offset), so it can address the whole
64-bit range of the protocol.

Only one mode can be active at a time—shared and exclusive are mutually exclusive. The lock is associated with the open handle and is automatically released when the file is closed.

## Oplocks, leases, and their breaks

An oplock or a lease lets the client cache a file: reads (``SMBFile/OpLock/LeaseState/readCaching``), writes
(``SMBFile/OpLock/LeaseState/writeCaching``), and the open handle itself (``SMBFile/OpLock/LeaseState/handleCaching``).
Ask for one when opening the file:

```swift
let file = try await connection.openFile(
    [.read, .write],
    path: "report.docx",
    opLock: .lease([.readCaching, .writeCaching, .handleCaching])
)
```

When another client opens the file in a way that conflicts with that caching, the server breaks the oplock or lease:
it lowers what this client may cache. ``SMBFile/opLockBreaks`` delivers those breaks. For a lease that held write
caching, the server holds the other client's open back until this client has written its cached changes and
acknowledged the break:

```swift
for try await opLockBreak in file.opLockBreaks {
    if case let .lease(_, to) = opLockBreak.change, !to.contains(.writeCaching) {
        try await writeCachedChanges(to: file)
    }
    if opLockBreak.requiresAcknowledgement {
        try await file.acknowledgeOpLockBreak()
    }
}
```

- While the breaks are iterated, SwiftSMB services the connection in the background, so breaks arrive even when the
  connection is otherwise idle.
- Acknowledge promptly: the server waits 35 seconds at most, then lowers the lease to no caching by itself. Pass
  `keeping:` to keep less than the server allows.
- Breaks that arrive while nobody iterates, and breaks of classic oplocks (``SMBFile/OpLock/levelII``,
  ``SMBFile/OpLock/exclusive``, ``SMBFile/OpLock/batch``), are acknowledged by SwiftSMB with the level the server
  asked for. They are still delivered, with ``SMBFile/OpLock/Break/requiresAcknowledgement`` set to `false`.
- Iteration ends when the file is closed or the connection is disconnected. A file opened without an oplock has no
  breaks.
