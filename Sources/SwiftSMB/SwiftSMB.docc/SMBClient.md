# ``SwiftSMB/SMBClient``

A client connected to one share on an SMB server.

## Overview

``init(_:share:credentials:configuration:)`` connects and authenticates, so a client that exists is connected, and
every operation after that goes through it: listing, reading, writing, copying, watching, and the rest.

Operations on one client run one at a time, in the order they were requested, except metadata queries and positional
reads and writes, which share the connection when they are requested together. To run other work in parallel, open more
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
- ``SMBURL``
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
- ``negotiatedDialect``
- ``serverGUID``
- ``sessionID``
- ``maxReadSize``
- ``maxWriteSize``

### Timeouts and keep-alive

- ``timeout``
- ``latency``
- ``startKeepAlive(_:)``
- ``stopKeepAlive()``
- ``isKeepAliveRunning``

### Listing and inspecting

- ``listDirectory(path:recursive:followLinks:)``
- ``listDirectory(path:matching:)``
- ``stat(path:)``
- ``statFile(path:)``
- ``statDirectory(path:)``
- ``canonicalPath(path:)``
- ``streams(path:)``
- ``filesystemStat(path:)``

### Reading snapshots

- ``snapshots()``
- ``fork(at:)``
- ``snapshot``
- ``SMBSnapshot``

### Creating, renaming, and deleting

- ``createDirectory(path:makePath:)``
- ``rename(from:to:overwrite:)``
- ``delete(path:)``
- ``deleteFile(path:)``
- ``deleteDirectory(path:)``
- ``truncateFile(path:toSize:)``

### Copying and comparing on the share

- ``copyFile(from:to:overwrite:)``
- ``copyFile(from:to:overwrite:continuation:)``
- ``compareFiles(_:_:scan:maximumBlockSize:minimumCoverage:)``
- ``compareFiles(local:remote:scan:maximumBlockSize:minimumCoverage:)``
- ``FileCompareScan``

### Reading and writing whole files

- ``loadFile(path:blockSize:)``
- ``dumpToFile(_:path:flags:blockSize:)``

### Opening handles

- ``openFile(_:path:stream:sharing:opLock:)``
- ``openDirectory(path:matching:)``

### Uploading and downloading

- <doc:UploadsAndDownloads>
- ``upload(from:to:resume:overwrite:atomic:makePath:bufferSize:continuation:)``
- ``download(from:to:resume:overwrite:atomic:bufferSize:continuation:)``
- ``upload(from:to:length:startFromFileOffset:overwrite:atomic:makePath:bufferSize:continuation:)``
- ``download(from:to:startFromFileOffset:bufferSize:continuation:)``
- ``TransferProgress``
- ``SMBFileTransferErrors``
- ``acceptedReadBlockSize``
- ``acceptedWriteBlockSize``

### Links, attributes, and security

- <doc:FileProperties>
- ``createSymLink(path:destination:isDirectory:isAbsolute:)``
- ``createHardLink(path:existingPath:)``
- ``followLink(path:bufferSize:)``
- ``attributes(path:)``
- ``changeAttributes(path:_:)``
- ``changeDate(path:creation:modification:change:access:)``
- ``accessRights(path:)``
- ``securityDescriptor(path:)``
- ``setSecurityDescriptor(_:path:)``

### Watching for changes

- <doc:WatchingFileSystemChanges>
- ``watchDirectory(path:recursive:filter:)``

### Caching reads

- <doc:BlockLevelCache>
- ``attachCache(_:)``
- ``detachCache()``
- ``hasCacheAttached()``
- ``SMBClientWithCache``
