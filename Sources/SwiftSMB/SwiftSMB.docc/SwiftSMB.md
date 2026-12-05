# ``SwiftSMB``

Browse, read, write, and watch files on SMB2 and SMB3 shares from Swift.

@Metadata {
    @PageImage(purpose: card, source: "banner", alt: "SwiftSMB: SMB2 and SMB3 file shares for Swift")
    @PageColor(blue)
}

## Overview

SwiftSMB is a Swift-first client for SMB2 and SMB3 file shares, the protocol behind Windows file sharing, Samba, and
most NAS devices. It wraps the proven [`libsmb2`](https://github.com/sahlberg/libsmb2) library in an API that is
`async`, strictly concurrency-checked, and built from plain Swift types, so there are no system tools to shell out to
and no C pointers to manage.

```swift
import SwiftSMB

let server = SMB.Server(host: "RASPBERRYPI.local")
let credentials = SMB.Credentials(user: "Anna", password: "1987")

let shares = try await SMB.listShares(server: server, credentials: credentials)

let connection = try await SMB.connect(server: server, credentials: credentials, share: "Documents")
defer { try? await connection.disconnect() }

for entry in try await connection.listDirectory(at: "Anna/Inbox") {
    print(entry.name, entry.stat.size)
}
```

Everything that talks to the server is `async` and cancellable. The handles (``SMB/Connection``, ``SMB/File``,
``SMB/Directory``, ``SMB/NotifyWatcher``) are `Sendable`, and the library runs on macOS, iOS, tvOS, watchOS, visionOS,
Linux, Android, and Windows.

Two optional products build on the core library, and have documentation of their own:
[SwiftSMBAVFoundation](https://ruinelson.github.io/SwiftSMB/documentation/swiftsmbavfoundation) plays media straight from a share with `AVPlayer`, and
[SwiftSMBEXIFKit](https://ruinelson.github.io/SwiftSMB/documentation/swiftsmbexifkit) reads and edits image metadata, thumbnails included, without
downloading the image.

## Topics

### Essentials

- <doc:GettingStarted>
- <doc:SwiftSMB-Tutorials>

### Guides

- <doc:Connections>
- <doc:FileManagement>
- <doc:FileProperties>
- <doc:FileAndDirectoryHandles>
- <doc:UploadsAndDownloads>
- <doc:WatchingFileSystemChanges>
- <doc:BlockLevelCache>
- <doc:ErrorHandling>

### Entry points

- ``SMB``
- ``SMB/listShares(server:credentials:configuration:includeHidden:detail:)``
- ``SMB/connect(server:credentials:share:configuration:)``
- ``SMB/parseURL(_:)``

### Servers, shares, and connections

- ``SMB/Server``
- ``SMB/Credentials``
- ``SMB/Configuration``
- ``SMB/Share``
- ``SMB/ParsedURL``
- ``SMB/Connection``
- ``SMB/KeepAliveConfiguration``
- ``SMB/KeepAliveProblem``

### Files and directories

- ``SMB/File``
- ``SMB/Directory``
- ``SMB/DirectoryEntry``
- ``SMB/Stat``
- ``SMB/FilesystemStat``
- ``SMB/FileAttributes``
- ``SMB/NodeType``
- ``SMB/ItemExistence``
- ``SMB/FileCompareScan``
- ``SMB/Offset``

### Watching for changes

- ``SMB/NotifyWatcher``
- ``SMB/NotifyChange``
- ``SMB/NotifyFilter``
- ``SMB/NotifyOptions``

### Caching reads

- ``SMB/ReferenceCache``
- ``SMB/InMemoryCacheStorage``
- ``SMB/BlockLevelReadCache``
- ``SMB/CacheStorage``
- ``SMB/CacheFileID``
- ``SMB/CacheRequestID``
- ``SMB/CachedStat``
- ``SMB/CacheBlockSource``

### Security and negotiation

- ``SMB/Dialect``
- ``SMB/NegotiatedDialect``
- ``SMB/AuthenticationMethod``
- ``SMB/SecurityMode``
- ``SMB/SecurityDescriptor``
- ``SMB/SecurityIdentifier``
- ``SMB/AccessControlList``
- ``SMB/AccessControlEntry``
- ``SMB/AccessMask``

### Errors

- ``SMB/Error``
- ``SMB/SMBStatus``
- ``SMB/SMBStatusSeverity``

### Library information

- ``SMB/libsmb2Version``
- ``SMB/LibraryVersion``
