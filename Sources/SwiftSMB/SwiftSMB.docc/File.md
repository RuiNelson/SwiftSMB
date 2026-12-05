# ``SwiftSMB/SMB/File``

An open file on a share, with its own offset.

## Overview

Open a file with ``SMB/Connection/openFile(at:accessMode:options:opLock:)``. A handle reads and writes at its current
offset, which ``seek(offset:from:)`` moves, or at an explicit offset, which leaves the current one alone and lets
several tasks share one handle.

```swift
let file = try await connection.openFile(at: "Anna/Inbox/report.pdf")
defer { try? await file.close() }

let header = try await file.read(upTo: 1024, atOffset: 0)
```

A handle closes when it is deallocated, but closing it explicitly releases it on the server right away. A server won't
let anyone delete or rename an open file.

## Topics

### Essentials

- <doc:FileAndDirectoryHandles>
- ``path``
- ``isOpen``
- ``close()``

### Opening a file

- ``AccessMode``
- ``OpenOptions``

### Reading and writing

- ``read(upTo:transferChunkSize:)``
- ``read(upTo:atOffset:transferChunkSize:)``
- ``write(_:transferChunkSize:)``
- ``write(_:atOffset:transferChunkSize:)``

### Moving the offset

- ``seek(offset:from:)``
- ``SeekOrigin``

### Inspecting and resizing

- ``stat()``
- ``truncate(toLength:)``
- ``sync()``

### Locking byte ranges

- ``lock(_:nonBlocking:range:)-(_,_,Range<Int64>?)``
- ``lock(_:nonBlocking:range:)-(_,_,Range<SMB.Offset>)``
- ``unlock(range:)-(Range<Int64>?)``
- ``unlock(range:)-(Range<SMB.Offset>)``
- ``LockMode``

### Oplocks and leases

- ``OpLock``
- ``LeaseState``
- ``opLockBreaks``
- ``acknowledgeOpLockBreak(keeping:)``
- ``OpLockBreak``
- ``OpLockBreaks``
