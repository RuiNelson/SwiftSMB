# ``SwiftSMB/SMBFile``

An open file on a share, with its own offset.

## Overview

Open a file with ``SMBClient/openFile(_:path:opLock:)``. A handle reads and writes at its current
offset, which ``seek(offset:from:)`` moves, or at an explicit offset, which leaves the current one alone and lets
several tasks share one handle.

```swift
let file = try await connection.openFile([.read], path: "Anna/Inbox/report.pdf")
defer { try? await file.close() }

let header = try await file.pread(upTo: 1024, at: 0)
```

A handle closes when it is deallocated, but closing it explicitly releases it on the server right away. A server won't
let anyone delete or rename an open file.

## Topics

### Essentials

- <doc:FileAndDirectoryHandles>
- ``path``
- ``closed``
- ``close()``
- ``SMBFileProtocol``

### Opening a file

- ``SMBOpenFlags``

### Reading and writing

- ``read(upTo:transferChunkSize:)``
- ``readAll(transferChunkSize:)``
- ``pread(upTo:at:transferChunkSize:)``
- ``write(_:transferChunkSize:)``
- ``pwrite(_:at:transferChunkSize:)``

### Moving the offset

- ``seek(offset:from:)``
- ``SMBSeekOrigin``

### Inspecting and resizing

- ``stat``
- ``truncate(toSize:)``
- ``fsync()``

### Locking byte ranges

- ``lock(_:nonBlocking:range:)``
- ``unlock(range:)``
- ``SMBLockMode``

### Oplocks and leases

- ``SMBOpLock``
- ``SMBLeaseState``
- ``opLockBreaks``
- ``acknowledgeOpLockBreak(keeping:)``
- ``SMBOpLockBreak``
- ``SMBOpLockBreaks``
