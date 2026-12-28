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

let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")

let shares = try await SMBClient.listShares(server, credentials: credentials)

let connection = try await SMBClient(server, share: "Documents", credentials: credentials)
defer { try? await connection.close() }

for entry in try await connection.listDirectory(path: "Anna/Inbox") {
    print(entry.name, entry.stat.size)
}
```

Everything that talks to the server is `async` and cancellable. The handles (``SMBClient``, ``SMBFile``,
``SMBDirectory``, ``SMBNotifyWatcher``) are `Sendable`, and the library runs on macOS, iOS, tvOS, watchOS, visionOS,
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

- ``SMBClient``
- ``SMBClient/listShares(_:credentials:configuration:includeHidden:detail:)``
- ``SMBClient/init(_:share:credentials:configuration:)``
- ``SMBURL``
- ``SMBClientProtocol``
- ``SMBFileProtocol``
- ``SMBClientWithCache``

### Servers, shares, and connections

- ``SMBLocation``
- ``SMBCredentials``
- ``SMBConfiguration``
- ``SMBShare``
- ``SMBKeepAlive``

### Files and directories

- ``SMBFile``
- ``SMBDirectory``
- ``SMBDirectoryEntry``
- ``SMBStat``
- ``SMBTimestamp``
- ``SMBFilesystemStat``
- ``SMBFileAttributes``
- ``SMBNodeType``
- ``SMBFileCompareScan``
- ``SMBOpenFlags``
- ``SMBFileSharing``
- ``SMBStream``
- ``SMBSnapshot``
- ``SMBSeekOrigin``
- ``SMBLockMode``
- ``SMBOpLock``
- ``SMBOpLock/LeaseState``
- ``SMBOpLock/Break``
- ``SMBOpLock/BreakSequence``
- ``FileOffset``
- ``FileSize``

### Transferring files

- ``SMBTransferProgress``
- ``SMBFileTransferErrors``

### Watching for changes

- ``SMBNotifyWatcher``
- ``SMBNotifyWatcher/Change``
- ``SMBNotifyWatcher/Filter``

### Caching reads

- ``SMBReferenceCache``
- ``SMBInMemoryCacheStorage``
- ``SMBBlockLevelReadCache``
- ``SMBCacheStorage``
- ``SMBCacheFileID``
- ``SMBCacheRequestID``
- ``SMBCachedStat``
- ``SMBCacheBlockSource``

### Security and negotiation

- ``SMBConfiguration/Dialect``
- ``SMBConfiguration/DialectPreference``
- ``SMBConfiguration/Authentication``
- ``SMBSecurityDescriptor``
- ``SMBSecurityDescriptor/SID``
- ``SMBSecurityDescriptor/AccessControlList``
- ``SMBSecurityDescriptor/AccessControlEntry``
- ``SMBSecurityDescriptor/AccessMask``

### Errors

- ``SMBError``
- ``SMBMisuseError``
- ``SMBStatus``
- ``SMBStatus/Severity``

### Library information

- ``SMBClient/libsmb2Version``
- ``SMBLibraryVersion``
