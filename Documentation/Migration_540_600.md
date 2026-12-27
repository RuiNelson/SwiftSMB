# Migrating from SwiftSMB 5.4.0 to 6.0.0

> **Work in progress.** 6.0.0 is not released. This guide grows with each breaking change made on the `v600` branch.

## Before you update

While still on 5.4.0, resolve every deprecation warning that comes from SwiftSMB. 6.0.0 removes those APIs, and their
replacements already exist in 5.4.0, so you can make these changes, build, and test before you update. See
[Deprecated APIs removed](#deprecated-apis-removed).

6.0.0 gives SwiftSMB the shape of [SwiftSFTP](https://github.com/RuiNelson/SwiftSFTP): a client and a file, each with a
protocol, and the same names for the same operations. Almost every change is a rename that the compiler reports. The ones
it cannot report are few, so check them first.

## Changes the compiler does not report

- **`closed` is the opposite of `isConnected` and `isOpen`.** Replace `connection.isConnected` with `!client.closed`.
- **Uploads and downloads refuse a destination that already exists.** They used to replace it. Pass `overwrite: true` to
  keep doing so. See [Transfers](#transfers).
- **Returning `false` from a progress closure throws** `SMBFileTransferErrors.transferCancelled`, also from `copyFile`. The
  call used to return normally.
- **The last two progress arguments changed meaning.** They are the size of the latest block and the seconds since the
  previous call, not two speeds. The closure is no longer called once more at the end, so a transfer of an empty file never
  calls it.
- **Errors about the files of a transfer have a type of their own.** A missing source or an existing destination throws
  `SMBFileTransferErrors`, which `catch let error as SMBError` does not catch.
- **The text of `SMBCredentials` includes the password.** It used to be redacted. See
  [`debugDescription` is removed](#debugdescription-is-removed).

## Update the dependency

Once 6.0.0 is released, change the requirement in `Package.swift`:

```swift
// 5.4.0
.package(url: "https://github.com/RuiNelson/SwiftSMB.git", from: "5.4.0"),

// 6.0.0
.package(url: "https://github.com/RuiNelson/SwiftSMB.git", from: "6.0.0"),
```

`from: "5.4.0"` never resolves to 6.0.0, so nothing changes in your project until you edit this line.

## Breaking changes

### The `SMB` namespace is gone

- **Affects:** everyone
- **Compiler error:** yes

Every type is at the top level, with the `SMB` prefix: `SMB.Error` is `SMBError`, `SMB.Stat` is `SMBStat`,
`SMB.ReferenceCache` is `SMBReferenceCache`, and so on. These do not follow that rule:

| 5.4.0 | 6.0.0 |
|---|---|
| `SMB.Connection` | `SMBClient` |
| `SMB.Server` | `SMBLocation` |
| `SMB.SMBStatus`, `SMB.SMBStatusSeverity` | `SMBStatus`, `SMBStatusSeverity` |
| `SMB.Offset` | `FileOffset`, and `FileSize` for sizes; both are `UInt64` |
| `SMB.File.SeekOrigin`, `LockMode`, `OpLock`, `LeaseState`, `OpLockBreak`, `OpLockBreaks` | `SMBSeekOrigin`, `SMBLockMode`, `SMBOpLock`, `SMBLeaseState`, `SMBOpLockBreak`, `SMBOpLockBreaks` |
| `SMB.File.AccessMode`, `SMB.File.OpenOptions` | `SMBOpenFlags` |
| `SMB.Connection.FileProgress`, `AsyncFileProgress` | `SMBTransferProgress` |
| `SMB.Connection.FromArgument` | Removed; see [Transfers](#transfers) |

Types nested in the others stay nested, such as `SMBShare.Detail` and `SMBConfiguration.Signing`.

`InvalidArgumentOperation` cases that began with `smbConnection` begin with `smbClient`, and follow the new method names.

### Connecting and listing shares

- **Affects:** everyone
- **Compiler error:** yes

`SMBClient` connects in its initializer, so a client that exists is connected.

```swift
// 5.4.0
let shares = try await SMB.listShares(server: server, credentials: credentials)
let connection = try await SMB.connect(server: server, credentials: credentials, share: "Documents")

// 6.0.0
let shares = try await SMBClient.listShares(server, credentials: credentials)
let client = try await SMBClient(server, share: "Documents", credentials: credentials)
```

`SMB.parseURL(_:)` and `SMB.libsmb2Version` are `SMBClient.parseURL(_:)` and `SMBClient.libsmb2Version`.

### Client methods

- **Affects:** everyone
- **Compiler error:** yes, except for the value of `closed`

| `SMB.Connection` | `SMBClient` |
|---|---|
| `disconnect()`, `disconnectGracefully()` | `close()`, `closeGracefully()` |
| `isConnected` | `closed`, **with the opposite value** |
| `echo()` | `latency` |
| `openFile(at:accessMode:options:opLock:)` | `openFile(_:path:opLock:)` |
| `makeDirectory(at:makePath:)` | `createDirectory(path:makePath:)` |
| `removeFile(at:)` | `deleteFile(path:)` |
| `removeDirectory(at:)` | `deleteDirectory(path:)` |
| `removeItem(at:)` | `delete(path:)` |
| `move(from:to:)` | `rename(from:to:)` |
| `truncateFile(at:toLength:)` | `truncateFile(path:toSize:)` |
| `readLink(at:bufferSize:)` | `followLink(path:bufferSize:)` |
| `makeLink(at:pointingTo:isDirectory:isAbsolute:)` | `createSymLink(path:destination:isDirectory:isAbsolute:)` |
| `makeHardLink(at:pointingTo:)` | `createHardLink(path:existingPath:)` |
| `statFilesystem(at:)` | `filesystemStat(path:)` |
| `negotiatedDialectKind` | `negotiatedDialect` |
| `dumpToFile(_:to:options:chunkSize:)` | `dumpToFile(_:path:flags:chunkSize:)`; the flags must include `.write` |

`openDirectory`, `listDirectory`, `watchDirectory`, `stat`, `itemExists`, `attributes`, `changeAttributes`, `changeDate`,
`setSecurityDescriptor`, `loadFile`, `makeAsset`, `makePlayerItem`, `imageMetadata`, `writeImageMetadata`, and
`removeImageMetadata` keep their names, with `path:` in place of `at:`.

The behavior is that of 5.4.0: `stat(path:)`, for example, still throws when there is nothing at the path.

### Open flags

- **Affects:** `openFile`
- **Compiler error:** yes

One option set replaces the access mode and the options. It must include `.read`, `.write`, or both.

```swift
// 5.4.0
let file = try await connection.openFile(at: "log.txt", accessMode: .readWrite, options: [.create, .append])

// 6.0.0
let file = try await client.openFile([.read, .write, .create, .append], path: "log.txt")
```

### File methods

- **Affects:** code that uses file handles
- **Compiler error:** yes, except for the value of `closed`

| `SMB.File` | `SMBFile` |
|---|---|
| `isOpen` | `closed`, **with the opposite value**; also in `SMBDirectory` |
| `read()` | `readAll()` |
| `read(upTo:transferChunkSize:)`, with `Int64` | the same, with `FileSize` |
| `read(upTo:atOffset:transferChunkSize:)` | `pread(upTo:at:transferChunkSize:)` |
| `write(_:atOffset:transferChunkSize:)` | `pwrite(_:at:transferChunkSize:)` |
| `sync()` | `fsync()` |
| `truncate(toLength:)` | `truncate(toSize:)` |
| `stat()` | `stat`, a property |
| `lock` and `unlock` with a `Range<Int64>` | with a `Range<FileOffset>` |
| `seek(offset:from:)`, with `Int64` | the same, with `FileOffset`: see [Offsets and sizes](#offsets-and-sizes) |

### Offsets and sizes

- **Affects:** code that passes or keeps byte counts in variables
- **Compiler error:** yes

Every offset is a `FileOffset` and every byte count a `FileSize`, both `UInt64`. They used to be a mix of `Int`, `Int64`,
`UInt32`, and `UInt64`. Literals need no change; convert the count of a `Data` with `FileSize(data.count)`.

| API | 5.4.0 | 6.0.0 |
|---|---|---|
| `upTo:` and `transferChunkSize:` in `SMBFile`, and the result of its `write` | `Int64` | `FileSize` |
| `chunkSize:` of `loadFile` and `dumpToFile`, `bufferSize:` of `followLink` | `Int` | `FileSize` |
| `maxReadSize`, `maxWriteSize` | `UInt32` | `FileSize` |
| `acceptedReadBlockSize`, `acceptedWriteBlockSize`, `SMBConfiguration.transferBlockSize` | `Int` | `FileSize` |
| `SMBFilesystemStat.blockSize`, `fragmentSize` | `UInt32` | `FileSize` |
| `upTo:` in `SMBBlockLevelReadCache` and `SMBCacheStorage` | `Int` | `FileSize` |
| `SMBInMemoryCacheStorage.byteBudget`, `byteCount` | `Int` | `FileSize` |
| Offset of `seek(offset:from:)` | `Int64` | `FileOffset` |

`seek` therefore only moves forward from its origin. To go back, compute the position:

```swift
// 5.4.0
try await file.seek(offset: -512, from: .current)
try await file.seek(offset: -1024, from: .end)

// 6.0.0
let position = try await file.seek(offset: 0, from: .current)
try await file.seek(offset: position - 512, from: .start)

let size = try await file.stat.size
try await file.seek(offset: size - 1024, from: .start)
```

Converting a negative `Int64` with `FileOffset(_:)` stops the program, so look for negative offsets before you add a conversion.

### Transfers

- **Affects:** `uploadFile`, `downloadFile`, `streamToRemote`, `streamFromRemote`, `copyFile`
- **Compiler error:** for the names; the behavior changes too

```swift
// 5.4.0
try await connection.uploadFile(local: url, remote: "report.pdf", maxBlockSize: 262_144) { done, total, _, speed in
    print("\(done) of \(total), \(speed) bytes/s")
    return true
}

// 6.0.0
try await client.upload(from: url, to: "report.pdf", overwrite: true, maxBlockSize: 262_144) { done, total, size, elapsed in
    print("\(done) of \(total), \(Double(size) / elapsed) bytes/s")
    return true
}
```

| 5.4.0 | 6.0.0 |
|---|---|
| `uploadFile(local:remote:…)` | `upload(from:to:…)` |
| `downloadFile(remote:local:…)` | `download(from:to:…)` |
| `streamToRemote(remote:stream:…)` | `upload(from:to:…)`, with an `InputStream` |
| `streamFromRemote(remote:stream:…)` | `download(from:to:…)`, with an `OutputStream` |
| `from: .offset(byte:)` with files | `resume: true`, which continues from the current size of the destination |
| `from: .offset(byte:)` with streams | `startFromFileOffset:` |
| `options:` | `overwrite: true` replaces an existing destination |

`maxBlockSize`, `atomic`, and `makePath` are as before. An atomic transfer that stops leaves nothing to resume: use `atomic: false` for
transfers you want to continue with `resume: true`.

`copyFile` has one form with a progress closure, an `SMBTransferProgress`, and still reports an existing destination with
`SMBError`.

### Deprecated APIs removed

- **Affects:** code that still uses an API deprecated in 5.4.0
- **Compiler error:** yes

| Removed | Use instead |
|---|---|
| `SMB.Connection.negotiatedDialect`, a `UInt16` | `negotiatedDialect`, now an `SMBNegotiatedDialect`; its `rawValue` is the raw dialect revision |
| `SMB.Configuration.requiresSigning` | `signing` |
| `SMB.Configuration` initializer with `requiresSigning:` | The initializer with `signing:` |

`signing` has the same three states as `requiresSigning`:

| `requiresSigning` | `signing` |
|---|---|
| `nil` | `.automatic` |
| `false` | `.disabled` |
| `true` | `.required` |

```swift
// 5.4.0
let configuration = SMB.Configuration(requiresSigning: true)
let revision = try await connection.negotiatedDialect

// 6.0.0
let configuration = SMBConfiguration(signing: .required)
let revision = try await client.negotiatedDialect.rawValue
```

`negotiatedDialect` is the new name of `negotiatedDialectKind`, which 5.4.0 had beside the raw revision. Code that only
prints the old `negotiatedDialect` still compiles, and now prints the case.

Stored configurations need no migration: `SMBConfiguration` still encodes and decodes the `requiresSigning` key.

### `debugDescription` is removed

- **Affects:** code that calls `debugDescription`, or shows or compares the text of a value
- **Compiler error:** only for calls to `debugDescription`

The types no longer conform to `CustomDebugStringConvertible`. Use `String(describing:)`, or put the value in a string:
Swift then writes its own description. The text changes: an option set, for example, shows its `rawValue` instead of the names of
its flags, and `SMBSecurityIdentifier` its fields instead of `S-1-1-0`.

`SMBError`, `SMBStatus`, `SMBLocation`, and `SMBLibraryVersion` keep their `description`.

**Printing or logging an `SMBCredentials` now shows its password.** Its `debugDescription` used to write `<redacted>` instead.
Look for places that log credentials, or a value that holds them, before you update.

### `ReferenceCache.close()` is removed

- **Affects:** code that uses `SMB.ReferenceCache`
- **Compiler error:** yes

A cache no longer has `close()`, as in SwiftSFTP. Releasing it leaves the bytes it stored in its storage, which evicts
them as it evicts any others. To drop them at once, call `removeAll()`, which is now public; the cache keeps working
afterwards.

```swift
// 5.4.0
connection.detachCache()
await cache.close()
try await control.disconnect()

// 6.0.0
client.detachCache()
await cache.removeAll() // optional
try await control.close()
```

The control connection is still yours to close. `close()` used to wait for the checks running over it; now those that are
still running when you close it fail, as checks the server could not answer do. If several caches share a storage and you
relied on `close()` to free the budget, call `removeAll()`.

## New in 6.0.0

- `SMBClientProtocol`, `SMBFileProtocol`, and `SMBClientWithCache` describe the client and the file, so that you can write
  code against them and replace them in tests. `openDirectory`, `watchDirectory`, and `opLockBreaks` belong to `SMBClient`
  and `SMBFile` alone.
- `SMBStat`, `SMBDirectoryEntry`, and `SMBFilesystemStat` have public initializers.
- The minimum iOS version is 15, down from 16.

<!--
Add one section per breaking change, in the same commit as the change. Say whether the compiler reports it: a change in
behavior that still compiles is the one adopters miss.

### <What changed>

- **Affects:** <the API, and who uses it>
- **Compiler error:** yes | no (behavior change)

<What changed and why, in one or two sentences.>

```swift
// 5.4.0

// 6.0.0
```
-->
