# ``SwiftSMB/SMB/Connection``

An open connection to one share on an SMB server.

## Overview

Get a connection from ``SMB/connect(server:credentials:share:configuration:)``. It authenticates once, and every
operation after that goes through it: listing, reading, writing, copying, watching, and the rest.

Operations on one connection run one at a time, in the order they were requested. To run work in parallel, open more
connections with ``fork()``. A connection disconnects by itself when nothing refers to it any more, but calling
``disconnect()`` makes the end of its life explicit.

```swift
let connection = try await SMB.connect(server: server, credentials: credentials, share: "Documents")
defer { try? await connection.disconnect() }

let entries = try await connection.listDirectory(at: "Anna/Inbox")
```

## Topics

### Essentials

- <doc:Connections>
- <doc:GettingStarted>

### Disconnecting and running in parallel

- ``disconnect()``
- ``disconnectGracefully()``
- ``fork()``
- ``isConnected``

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
- ``echo()``
- ``startKeepAlive(_:)``
- ``stopKeepAlive()``
- ``isKeepAliveRunning``

### Listing and inspecting

- ``listDirectory(at:)``
- ``itemExists(at:)``
- ``stat(at:)``
- ``statFilesystem(at:)``

### Creating, moving, and removing

- ``makeDirectory(at:makePath:)``
- ``move(from:to:)``
- ``removeItem(at:)``
- ``removeFile(at:)``
- ``removeDirectory(at:)``
- ``truncateFile(at:toLength:)``

### Copying and comparing on the share

- ``copyFile(from:to:overwrite:)``
- ``compareFiles(_:_:scan:maximumBlockSize:minimumCoverage:)``
- ``compareFiles(local:remote:scan:maximumBlockSize:minimumCoverage:)``

### Reading and writing whole files

- ``loadFile(at:chunkSize:)``
- ``dumpToFile(_:to:options:chunkSize:)``

### Opening handles

- ``openFile(at:accessMode:options:opLock:)``
- ``openDirectory(at:)``

### Uploading and downloading

- <doc:UploadsAndDownloads>
- ``uploadFile(local:remote:from:options:maxBlockSize:makePath:atomic:continuation:)-(_,_,_,_,_,_,_,SMB.Connection.FileProgress)``
- ``downloadFile(remote:local:from:options:maxBlockSize:atomic:continuation:)-(_,_,_,_,_,_,SMB.Connection.FileProgress)``
- ``streamToRemote(remote:stream:length:from:options:maxBlockSize:makePath:atomic:continuation:)``
- ``streamFromRemote(remote:stream:from:options:maxBlockSize:continuation:)``
- ``FromArgument``
- ``FileProgress``
- ``AsyncFileProgress``
- ``acceptedReadBlockSize(_:)``
- ``acceptedWriteBlockSize(_:)``

### Links, attributes, and security

- <doc:FileProperties>
- ``makeLink(at:pointingTo:isDirectory:isAbsolute:)``
- ``makeHardLink(at:pointingTo:)``
- ``readLink(at:bufferSize:)``
- ``attributes(at:)``
- ``changeAttributes(at:_:)``
- ``changeDate(at:creation:change:write:access:)``
- ``setSecurityDescriptor(_:at:)``

### Watching for changes

- <doc:WatchingFileSystemChanges>
- ``watchDirectory(at:options:filter:)``

### Caching reads

- <doc:BlockLevelCache>
- ``attachCache(_:)``
- ``detachCache()``
- ``hasCacheAttached()``
