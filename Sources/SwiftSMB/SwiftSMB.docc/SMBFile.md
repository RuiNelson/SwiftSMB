# ``SwiftSMB/SMBFile``

An open file on a share, with its own offset.

## Overview

Open a file with ``SMBClient/openFile(_:path:stream:sharing:opLock:)``. A handle reads and writes at its current
offset, which ``seek(offset:from:)`` moves, or at an explicit offset, which leaves the current one alone and lets
several tasks share one handle.

```swift
let file = try await connection.openFile([.read], path: "Anna/Inbox/report.pdf")
defer { try? await file.close() }

let header = try await file.pread(upTo: 1024, at: 0)
```

A handle closes when it is deallocated, but closing it explicitly releases it on the server right away. Until then the
server won't let anyone rename or delete the file, unless it was opened with ``SMBFileSharing/delete``.

## Topics

### Essentials

- <doc:FileAndDirectoryHandles>
- ``path``
- ``stream``
- ``closed``
- ``close()``
- ``SMBFileProtocol``

### Opening a file

- ``SMBOpenFlags``
- ``SMBFileSharing``
- ``SMBStream``

### Reading and writing

- ``read(upTo:blockSize:)``
- ``readAll(blockSize:)``
- ``pread(upTo:at:blockSize:)``
- ``write(_:blockSize:)``
- ``pwrite(_:at:blockSize:)``

### Moving the offset

- ``seek(offset:from:)``
- ``SMBSeekOrigin``

### Inspecting and resizing

- ``stat``
- ``truncate(toSize:)``
- ``fsync()``

### Working with sparse files

- ``setSparse(_:)``
- ``zero(_:)``
- ``allocatedRanges(in:)``

### Locking byte ranges

- ``lock(_:nonBlocking:range:)``
- ``unlock(range:)``
- ``SMBLockMode``

### Oplocks and leases

- ``SMBOpLock``
- ``SMBOpLock/LeaseState``
- ``opLockBreaks``
- ``acknowledgeOpLockBreak(keeping:)``
- ``SMBOpLock/Break``
- ``SMBOpLock/BreakSequence``
