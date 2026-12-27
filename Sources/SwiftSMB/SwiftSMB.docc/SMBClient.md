# ``SwiftSMB/SMBClient``

A client connected to one share on an SMB server.

## Overview

``init(_:share:credentials:configuration:)`` connects and authenticates, so a client that exists is connected, and
every operation after that goes through it: listing, reading, writing, copying, watching, and the rest.

Operations on one client run one at a time, in the order they were requested. To run work in parallel, open more
connections with ``fork()``. A client disconnects by itself when nothing refers to it any more, but calling
``close()`` makes the end of its life explicit.

```swift
let connection = try await SMBClient(server, share: "Documents", credentials: credentials)
defer { try? await connection.close() }

let entries = try await connection.listDirectory(path: "Anna/Inbox")
```

## Topics

### Essentials

- <doc:Connections>
- <doc:GettingStarted>
- ``init(_:share:credentials:configuration:)``
- ``listShares(_:credentials:configuration:includeHidden:detail:)``
- ``parseURL(_:)``
- ``SMBClientProtocol``

### Closing and running in parallel

- ``close()``
- ``closeGracefully()``
- ``fork()``
- ``closed``

### Describing the connection

- ``server``
- ``share``
- ``configuration``
- ``negotiatedDialectKind``
- ``serverGUID``
- ``sessionID``
- ``maxReadSize``
- ``maxWriteSize``

### Timeouts and keep-alive

- ``setTimeout(_:)``
- ``latency``
- ``startKeepAlive(_:)``
- ``stopKeepAlive()``
- ``isKeepAliveRunning``

### Listing and inspecting

- ``listDirectory(path:)``
- ``itemExists(path:)``
- ``stat(path:)``
- ``filesystemStat(path:)``

### Creating, renaming, and deleting

- ``createDirectory(path:makePath:)``
- ``rename(from:to:)``
- ``delete(path:)``
- ``deleteFile(path:)``
- ``deleteDirectory(path:)``
- ``truncateFile(path:toSize:)``

### Copying and comparing on the share

- ``copyFile(from:to:overwrite:)``
- ``copyFile(from:to:overwrite:continuation:)``
- ``compareFiles(_:_:scan:maximumBlockSize:minimumCoverage:)``
- ``compareFiles(local:remote:scan:maximumBlockSize:minimumCoverage:)``

### Reading and writing whole files

- ``loadFile(path:chunkSize:)``
- ``dumpToFile(_:path:flags:chunkSize:)``

### Opening handles

- ``openFile(_:path:opLock:)``
- ``openDirectory(path:)``

### Uploading and downloading

- <doc:UploadsAndDownloads>
- ``upload(from:to:resume:overwrite:atomic:makePath:maxBlockSize:continuation:)``
- ``download(from:to:resume:overwrite:atomic:maxBlockSize:continuation:)``
- ``upload(from:to:length:startFromFileOffset:overwrite:atomic:makePath:maxBlockSize:continuation:)``
- ``download(from:to:startFromFileOffset:maxBlockSize:continuation:)``
- ``SMBTransferProgress``
- ``SMBFileTransferErrors``
- ``acceptedReadBlockSize(_:)``
- ``acceptedWriteBlockSize(_:)``

### Links, attributes, and security

- <doc:FileProperties>
- ``createSymLink(path:destination:isDirectory:isAbsolute:)``
- ``createHardLink(path:existingPath:)``
- ``followLink(path:bufferSize:)``
- ``attributes(path:)``
- ``changeAttributes(path:_:)``
- ``changeDate(path:creation:change:write:access:)``
- ``setSecurityDescriptor(_:path:)``

### Watching for changes

- <doc:WatchingFileSystemChanges>
- ``watchDirectory(path:options:filter:)``

### Caching reads

- <doc:BlockLevelCache>
- ``attachCache(_:)``
- ``detachCache()``
- ``hasCacheAttached()``
- ``SMBClientWithCache``
