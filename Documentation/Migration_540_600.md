# Migrating from SwiftSMB 5.4.0 to 6.0.0

## Before you update

While still on 5.4.0, resolve every deprecation warning that comes from SwiftSMB. 6.0.0 removes those APIs, and their
replacements already exist in 5.4.0, so you can make these changes, build, and test before you update. See
[Deprecated APIs removed](#deprecated-apis-removed).

6.0.0 aligns SwiftSMB with [SwiftSFTP 4.0](https://github.com/RuiNelson/SwiftSFTP): a client and a file, each with a
protocol, shared names, shared semantics, and a shared three-tier error model. Almost every change is a rename or type
change that the compiler reports. The ones it cannot report are listed first — read them carefully.

## Changes the compiler does not report

- **`closed` is the opposite of `isConnected` and `isOpen`.** Replace `connection.isConnected` with `!client.closed`,
  and `file.isOpen` / `directory.isOpen` with `!file.closed` / `!directory.closed`.
- **`listDirectory(path:)` excludes `.` and `..`.** It used to return whatever the server sent, including `.` and `..`.
  (`SMBDirectory` still streams the raw server entries.)
- **`delete(path:)` succeeds when nothing exists at the path.** It used to throw `objectNameNotFound`.
- **`delete(path:)` removes a symbolic link itself.** On servers that follow links, such as Samba, it used to delete the
  contents of the directory the link leads to.
- **`deleteFile(path:)` only deletes files and links, and `deleteDirectory(path:)` only empty directories.**
  `removeFile(at:)` also deleted empty directories, and `removeDirectory(at:)` files. `deleteDirectory(path:)` throws
  when the directory is not empty; `removeDirectory(at:)` left it in place without an error.
- **`createDirectory(path:makePath:)` succeeds when a directory already exists at the path.** It used to throw
  `objectNameCollision`. If a regular file or link exists at the target, or an ancestor is neither a directory nor a
  link to one, it throws `SMBFileTransferErrors.remotePathIsAFile(path:)`.
- **Uploads and downloads refuse a destination that already exists.** They used to replace it. Pass `overwrite: true` to
  keep doing so. See [Transfers](#transfers).
- **A stream upload that resumes in place discards what the remote file holds past the offset.** With `atomic: false`
  and `startFromFileOffset:`, the file is truncated to the offset before the first block is written, so those bytes are
  lost even if the upload then fails. They used to stay after the uploaded ones when the file was longer.
- **Returning `false` from a progress closure throws** `SMBFileTransferErrors.transferCancelled`, also from `copyFile`.
  The call used to return normally.
- **The last two progress arguments changed meaning.** They are the size of the latest block and the seconds since the
  previous call, not two speeds. The closure is no longer called once more at the end, so a transfer of an empty file
  never calls it.
- **Errors about the files of a transfer (and `copyFile` / `createDirectory`) have a type of their own.** A missing
  source, an existing destination, a file/directory mismatch, or a short read/write throws `SMBFileTransferErrors`,
  which `catch let error as SMBError` does not catch.
- **Using a closed client, file, or directory is an `SMBMisuseError`.** In debug builds it stops with an
  `assertionFailure`; in release builds it throws `SMBMisuseError` instead of `SMBError`. Calling `close()` on a handle
  whose client is already closed is now a no-op rather than throwing.
- **Impossible programmer arguments trap with `precondition`.** Passing `upTo: 0`, `blockSize: 0`, `bufferSize: 0`, a
  zero/negative/`NaN` timeout, or a non-`file://` local URL now stops the process in all builds instead of returning
  empty `Data` or throwing `SMBError.invalidArgument`.
- **`SMBLocation("…")` with a string literal calls `ExpressibleByStringLiteral`.** Because `SMBLocation` now conforms
  to `ExpressibleByStringLiteral`, passing a string literal to `SMBLocation("bad:host:port")` invokes
  `init(stringLiteral:)` (non-optional) rather than `init?(_ string: String)`. Pass a `String` variable to validate
  untrusted input.
- **Cancelling a task interrupts a connection being established.** `SMBClient.init`, `fork()` and `listShares` throw
  `CancellationError` at once. They used to ignore the cancellation until the server answered or the timeout expired.
- **Timestamps have all the digits of the server.** Servers count in units of 100 nanoseconds, and timestamps used to be
  cut to the microsecond. A timestamp you stored with 5.4.0 can therefore differ from the one you now read for a file
  that did not change. Compare those up to the microsecond (`nanoseconds / 1000`), or store them again.
- **`SMBDirectory` reads its entries in parts, as you get to them.** `openDirectory` used to read the whole directory
  before it returned. A file that is created or deleted while you iterate may now be among the entries or not, and an
  error of the server can come from `readNext()`.
- **`SMBConfiguration.timeout` bounds a connection as a whole.** Each step of the negotiation used to have the timeout to
  itself, so connecting could take several times as long. An address that does not answer no longer uses it up when the
  server's name has others: the next one is tried after a moment.
- **The text of `SMBCredentials` includes the password.** It used to be redacted. See
  [`debugDescription` is removed](#debugdescription-is-removed).
- **`SMBConfiguration` Codable format changed.** Legacy `requiresSigning` and `requiresEncryption` JSON keys are removed;
  `encryption` and `signing` now encode directly as their `String` raw values (`"automatic"`, `"disabled"`, `"required"`),
  and `transferBlockSize` is now `blockSize`. The old keys are ignored, so a configuration stored with
  `"requiresEncryption": true` decodes with `encryption` set to `.automatic`. `dialect` was a number and is now a
  string; a stored number throws a `DecodingError`. Convert stored configurations before you decode them. See
  [Configuration and credentials](#configuration-and-credentials).

## Update the dependency

Change the requirement in `Package.swift`:

```swift
// 5.4.0
.package(url: "https://github.com/RuiNelson/SwiftSMB.git", from: "5.4.0"),

// 6.0.0
.package(url: "https://github.com/RuiNelson/SwiftSMB.git", from: "6.0.0"),
```

`from: "5.4.0"` never resolves to 6.0.0, so nothing changes in your project until you edit this line.

## Breaking changes

### The `SMB` namespace is gone, and SMB-specific types are nested

- **Affects:** everyone
- **Compiler error:** yes

Every top-level type moves out of `enum SMB` with the `SMB` prefix (`SMB.Error` → `SMBError`, `SMB.Stat` → `SMBStat`,
`SMB.ReferenceCache` → `SMBReferenceCache`, and so on), except those that only make sense with another type, which are
nested in it:

| 5.4.0 | 6.0.0 |
|---|---|
| `SMB.Connection` | `SMBClient` |
| `SMB.Server` | `SMBLocation` |
| `SMB.ParsedURL`, `SMB.parseURL(_:)` | `SMBURL`, `SMBURL(_:)` |
| `SMB.SMBStatus`, `SMB.SMBStatusSeverity` | `SMBStatus` (struct), `SMBStatus.Severity` |
| `SMB.Offset` | `FileOffset`, and `FileSize` for sizes; both are `UInt64` |
| `SMB.Dialect` | `SMBConfiguration.Dialect` (concrete dialect enum) and `SMBConfiguration.DialectPreference` (`.any`, `.atLeast(Dialect)`, `.exact(Dialect)`) |
| `SMB.AuthenticationMethod` | `SMBConfiguration.Authentication` |
| `SMB.SecurityMode` | Removed; use `SMBConfiguration.signing` |
| `SMB.KeepAliveConfiguration`, `SMB.KeepAliveProblem` | `SMBKeepAlive.Configuration`, `SMBKeepAlive.Problem` |
| `SMB.NotifyChange`, `SMB.NotifyFilter` | `SMBNotifyWatcher.Change`, `SMBNotifyWatcher.Filter` |
| `SMB.NotifyOptions` | Removed; pass `recursive: Bool` to `watchDirectory` |
| `SMB.File.AccessMode`, `SMB.File.OpenOptions` | `SMBFile.OpenFlags` |
| `SMB.File.SeekOrigin`, `LockMode`, `OpLock` | `SMBFile.SeekOrigin`, `SMBFile.LockMode`, `SMBFile.OpLock` |
| `SMB.File.LeaseState`, `OpLockBreak`, `OpLockBreaks` | `SMBFile.OpLock.LeaseState`, `SMBFile.OpLock.Break`, `SMBFile.OpLock.BreakSequence` |
| `SMB.SecurityIdentifier`, `AccessControlList`, `AccessControlEntry`, `AccessMask` | `SMBSecurityDescriptor.SID`, `.AccessControlList`, `.AccessControlEntry`, `.AccessMask` |
| `SMB.ItemExistence` | Removed; use `stat(path:)`, `statFile(path:)`, `statDirectory(path:)` |
| `SMB.Connection.FileProgress`, `AsyncFileProgress` | `SMBClient.TransferProgress` |
| `SMB.NodeType`, `SMB.FileAttributes` | `SMBStat.NodeType`, `SMBStat.Attributes` |
| `SMB.DirectoryEntry` | `SMBDirectory.Entry` |
| `SMB.FileCompareScan` | `SMBClient.FileCompareScan` |
| `SMB.LibraryVersion` | `SMBClient.LibraryVersion` |
| `SMB.CacheStorage`, `SMB.InMemoryCacheStorage`, `SMB.CacheFileID` | `SMBCache.Storage`, `SMBCache.InMemoryStorage`, `SMBCache.FileID` |
| `SMB.CacheRequestID`, `SMB.CachedStat`, `SMB.CacheBlockSource` | `SMBCache.RequestID`, `SMBCache.CachedStat`, `SMBCache.BlockSource` |
| `CanBeSMBShareName` | Removed; `isValidSMBShareName` is a property of `String` |
| `SMB.Connection.FromArgument` | Removed; see [Transfers](#transfers) |

### Connecting, URLs, and listing shares

- **Affects:** everyone
- **Compiler error:** yes

`SMBClient` connects in its initializer, so a client that exists is connected. `SMBLocation` also conforms to
`ExpressibleByStringLiteral` and `LosslessStringConvertible`, so string literals can be passed directly.

```swift
// 5.4.0
let shares = try await SMB.listShares(server: server, credentials: credentials)
let connection = try await SMB.connect(server: server, credentials: credentials, share: "Documents")
let parsed = try SMB.parseURL("smb://user@nas.local/Documents/file.txt")

// 6.0.0
let shares = try await SMBClient.listShares("nas.local", credentials: credentials)
let client = try await SMBClient("nas.local", share: "Documents", credentials: credentials)
let parsed = try SMBURL("smb://user@nas.local/Documents/file.txt")
// `parsed.location` is an `SMBLocation`, alongside `parsed.user`, `parsed.share`, and `parsed.path`.
```

`SMB.libsmb2Version` is now `SMBClient.libsmb2Version`.

### Configuration and credentials

- **Affects:** code using `SMBConfiguration` or `SMBCredentials`
- **Compiler error:** yes (except JSON Codable layout)

- `SMBConfiguration.dialect` (`SMBConfiguration.DialectPreference = .any`, with `.atLeast(Dialect)` and
  `.exact(Dialect)`) and `authentication` (`SMBConfiguration.Authentication = .automatic`) are no longer optional. The
  table below has the replacement of each dialect.
- `SMBConfiguration.Authentication.kerberos` is removed (libsmb2 in SwiftSMB has no GSSAPI/Kerberos support).
- `SMBConfiguration.securityMode` and `SMBSecurityMode` are removed; use `SMBConfiguration.signing`.
- `SMBConfiguration.timeout` is now `TimeInterval?` (`nil` or `.infinity` disables command timeouts; `<= 0` or `NaN`
  traps with `precondition`).
- `SMBConfiguration.transferBlockSize` is renamed to `blockSize: FileSize?` (`0` traps with `precondition`).
- `SMBCredentials` no longer conforms to `CustomDebugStringConvertible`: printing or logging it shows the password.

| `SMB.Dialect` | In JSON | `SMBConfiguration.DialectPreference` | In JSON |
|---|---|---|---|
| `nil` | no key | `.any` | `"any"`, or no key |
| `.any` | `0` | `.any` | `"any"` |
| `.anySMB2` | `2` | Removed, see below | |
| `.anySMB3` | `3` | `.atLeast(.smb3_00)` | `"atLeast:smb3_00"` |
| `.smb2_02` | `202` | `.exact(.smb2_02)` | `"exact:smb2_02"` |
| `.smb2_10` | `210` | `.exact(.smb2_10)` | `"exact:smb2_10"` |
| `.smb3_00` | `300` | `.exact(.smb3_00)` | `"exact:smb3_00"` |
| `.smb3_02` | `302` | `.exact(.smb3_02)` | `"exact:smb3_02"` |
| `.smb3_11` | `311` | `.exact(.smb3_11)` | `"exact:smb3_11"` |

`.anySMB2` has no equivalent: a preference can no longer offer both SMB 2 dialects without SMB 3. Use
`.exact(.smb2_10)` or `.exact(.smb2_02)` to stay on SMB 2, or `.any` to let the server choose.

### Negotiated client properties are synchronous, and `setTimeout` is a property

- **Affects:** code inspecting connection metadata or changing timeouts
- **Compiler error:** yes

Negotiated session properties are read once during `SMBClient.init` and exposed synchronously (no `try await`):

- `client.negotiatedDialect` (`SMBConfiguration.Dialect`)
- `client.serverGUID` (`UUID`)
- `client.sessionID` (`UInt64`)
- `client.maxReadSize` (`FileSize`)
- `client.maxWriteSize` (`FileSize`)
- `client.acceptedReadBlockSize` (`FileSize`)
- `client.acceptedWriteBlockSize` (`FileSize`)

The duplicate methods `acceptedReadBlockSize(_:)` and `acceptedWriteBlockSize(_:)` are removed.

`setTimeout(_: Int)` is replaced by `var timeout: TimeInterval { get set }`:

```swift
// 5.4.0
let dialect = try await connection.negotiatedDialectKind
try await connection.setTimeout(30)
try await connection.setTimeout(0)

// 6.0.0
let dialect = client.negotiatedDialect
client.timeout = 30
client.timeout = .infinity
```

### Client methods and behavior changes

- **Affects:** everyone
- **Compiler error:** yes for renames and return types; **no** for `closed`, `listDirectory`, `delete`, `createDirectory`

| `SMB.Connection` (5.4.0) | `SMBClient` (6.0.0) | Notes |
|---|---|---|
| `disconnect()`, `disconnectGracefully()` | `close()`, `closeGracefully()` | |
| `isConnected` | `closed` | **Opposite boolean value** |
| `echo()` | `latency` | |
| `openFile(at:accessMode:options:opLock:)` | `openFile(_:path:stream:sharing:opLock:)` | Single `SMBFile.OpenFlags` |
| `makeDirectory(at:makePath:)` | `createDirectory(path:makePath:)` | **Succeeds if dir already exists**; throws `SMBFileTransferErrors.remotePathIsAFile` if a file exists |
| `removeFile(at:)` | `deleteFile(path:)` | **No longer deletes empty directories** |
| `removeDirectory(at:)` | `deleteDirectory(path:)` | **No longer deletes files** |
| `removeItem(at:)` | `delete(path:)` | **No-op if path is missing; removes a link itself** |
| `move(from:to:)` | `rename(from:to:overwrite:)` | `overwrite: true` has the server replace an existing file in one step; the default still refuses it |
| `truncateFile(at:toLength:)` | `truncateFile(path:toSize:)` | |
| `readLink(at:bufferSize:)` | `followLink(path:bufferSize:)` | |
| `makeLink(at:pointingTo:isDirectory:isAbsolute:)` | `createSymLink(path:destination:isDirectory:isAbsolute:)` | |
| `makeHardLink(at:pointingTo:)` | `createHardLink(path:existingPath:)` | |
| `stat(at:) -> SMB.Stat` | `stat(path:) -> SMBStat?` | **Returns `nil` when missing** (no longer throws `objectNameNotFound`); also `statFile(path:)` and `statDirectory(path:)` |
| `itemExists(at:)` | Removed | Use `stat(path:)`, `statFile(path:)`, or `statDirectory(path:)` |
| `listDirectory(at:)` | `listDirectory(path:recursive:followLinks:)` | **Excludes `.` and `..`**; supports `recursive: Bool = false` |
| `statFilesystem(at:)` | `filesystemStat(path:)` | `SMBFilesystemStat` adds `totalBytes`, `volumeName` and `filesystemName`; `flags` is an option set |
| `changeDate(at:creation:change:write:access:)` | `changeDate(path:creation:modification:change:access:)` | `write:` renamed to `modification:` and moved before `change:` |
| `watchDirectory(at:options:filter:)` | `watchDirectory(path:recursive:filter:)` | `options: .recursive` → `recursive: true` |
| `loadFile(at:chunkSize:)` | `loadFile(path:blockSize:)` | `chunkSize:` → `blockSize:` |
| `dumpToFile(_:to:options:chunkSize:)` | `dumpToFile(_:path:flags:blockSize:)` | Flags must include `.write` |

`openDirectory`, `attributes`, `changeAttributes`, `setSecurityDescriptor`, `makeAsset`, `makePlayerItem`,
`imageMetadata`, `writeImageMetadata`, and `removeImageMetadata` keep their names, with `path:` in place of `at:`.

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

### File and directory handles

- **Affects:** code that uses `SMBFile` or `SMBDirectory`
- **Compiler error:** yes, except for the value of `closed` and `upTo: 0` trapping

| `SMB.File` (5.4.0) | `SMBFile` (6.0.0) | Notes |
|---|---|---|
| `isOpen` | `closed` | **Opposite boolean value**; also on `SMBDirectory` |
| `read() -> Data` | `readAll(blockSize:) -> Data?` | **Returns `nil` at EOF** |
| `read(upTo:transferChunkSize:) -> Data` | `read(upTo:blockSize:) -> Data?` | **Returns `nil` at EOF**; `upTo == 0` traps with `precondition` |
| `read(upTo:atOffset:transferChunkSize:) -> Data` | `pread(upTo:at:blockSize:) -> Data?` | **Returns `nil` at EOF**; `upTo == 0` traps with `precondition` |
| `write(_:transferChunkSize:)` | `write(_:blockSize:)` | Throws `SMBFileTransferErrors.shortWrite` on zero progress |
| `write(_:atOffset:transferChunkSize:)` | `pwrite(_:at:blockSize:)` | Throws `SMBFileTransferErrors.shortWrite` on zero progress |
| `sync()` | `fsync()` | |
| `truncate(toLength:)` | `truncate(toSize:)` | |
| `stat()` | `stat` | Async property |
| `lock` / `unlock` with `Range<Int64>` | `Range<FileOffset>` | |
| `seek(offset:from:)` with `Int64` | `FileOffset` | See [Offsets and sizes](#offsets-and-sizes) |

```swift
// 5.4.0
while true {
    let chunk = try await file.read(upTo: 65536)
    guard !chunk.isEmpty else { break }
    process(chunk)
}

// 6.0.0
while let chunk = try await file.read(upTo: 65536) {
    process(chunk)
}
```

`SMBDirectory` now conforms to `Identifiable` and `AsyncSequence`, so you can iterate it directly with
`for try await entry in directory`.

### `SMBStat`, `SMBStat.Timestamp`, and `SMBDirectory.Entry`

- **Affects:** code reading timestamps from `SMBStat` or constructing `SMBStat` / `SMBDirectory.Entry`
- **Compiler error:** yes

`SMBStat` replaces its 8 raw `*Seconds`/`*Nanoseconds` fields and 4 `Date` properties (`birthTime`, `modificationTime`,
`changeTime`, `accessTime`) with 4 `SMBStat.Timestamp` properties:

- `stat.creationTime` (was `birthTime` / `birthTimeSeconds` / `birthTimeNanoseconds`)
- `stat.modificationTime`
- `stat.changeTime`
- `stat.accessTime`

Each `SMBStat.Timestamp` exposes `seconds: Int64`, `nanoseconds: UInt64`, and `date: Date`, and conforms to
`Comparable`, `Hashable`, and `Sendable`.

`SMBDirectory.Entry` now also carries `path: String` (the share-relative path of the entry, especially useful with
`listDirectory(path:recursive: true)`).

`SMBFilesystemStat` adds `totalBytes: FileSize`, `volumeName: String?`, and `filesystemName: String?`.

### Filesystem statistics

- **Affects:** code that reads `flags`, `freeBlocks`, `freeBytes`, or the file counts of `SMBFilesystemStat`
- **Compiler error:** yes for `flags` and the file counts, no for the others (behavior change)

`maximumNameLength`, `filesystemID`, and `flags` now have the values the server reports. They were always `0`. `flags` is
an `SMBFilesystemStat.Flags` option set instead of a `UInt32`; its `rawValue` is the number.

`freeBlocks` and `freeBytes` now count all the free space of the volume. They used to repeat `availableBlocks` and
`availableBytes`, which a quota limits. Use the available ones to know how much the user can still write.

`fileCount`, `freeFileCount`, and `availableFileCount` are removed. SMB does not report them, so they were always `0`.

```swift
// 5.4.0
let canBeSparse = stat.flags & 0x40 != 0

// 6.0.0
let canBeSparse = stat.flags.contains(.sparseFiles)
```

### Access-control entries

- **Affects:** code that uses `SMBSecurityDescriptor.AccessControlEntry.Kind`
- **Compiler error:** yes, in a `switch` without a `default`

`Kind` is a `RawRepresentable` `struct` instead of an `enum`, because `SMBClient.securityDescriptor(path:)` now reads
the entries of a server, which can be of kinds that SwiftSMB has no name for. `.allowed`, `.denied` and `.systemAudit`
keep their names. `Kind(rawValue:)` no longer returns an optional.

`AccessControlList` adds `isProtected` and `isAutoInherited`, `false` by default. When you change a list that you read,
pass on what it says.

### Offsets and sizes

- **Affects:** code that passes or keeps byte counts in variables
- **Compiler error:** yes

Every offset is a `FileOffset` and every byte count a `FileSize`, both `UInt64`. They used to be a mix of `Int`, `Int64`,
`UInt32`, and `UInt64`. Literals need no change; convert the count of a `Data` with `FileSize(data.count)`.

| API | 5.4.0 | 6.0.0 |
|---|---|---|
| `upTo:` and `blockSize:` in `SMBFile`, and the result of its `write` | `Int64` | `FileSize` |
| `blockSize:` of `loadFile` and `dumpToFile`, `bufferSize:` of `followLink` | `Int` | `FileSize` |
| `maxReadSize`, `maxWriteSize` | `UInt32` | `FileSize` |
| `acceptedReadBlockSize`, `acceptedWriteBlockSize`, `SMBConfiguration.blockSize` | `Int` | `FileSize` |
| `SMBFilesystemStat.blockSize`, `fragmentSize` | `UInt32` | `FileSize` |
| `upTo:` in `SMBBlockLevelReadCache` and `SMBCache.Storage` | `Int` | `FileSize` |
| `SMBCache.InMemoryStorage.byteBudget`, `byteCount` | `Int` | `FileSize` |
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

Converting a negative `Int64` with `FileOffset(_:)` stops the program, so look for negative offsets before you add a
conversion.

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
try await client.upload(from: url, to: "report.pdf", overwrite: true, bufferSize: 262_144) { done, total, size, elapsed in
    print("\(done) of \(total), \(Double(size) / elapsed) bytes/s")
    return true
}

// Or without a progress closure:
try await client.upload(from: url, to: "report.pdf", overwrite: true)
```

| 5.4.0 | 6.0.0 |
|---|---|
| `uploadFile(local:remote:…)` | `upload(from:to:…)` |
| `downloadFile(remote:local:…)` | `download(from:to:…)` |
| `streamToRemote(remote:stream:…)` | `upload(from:to:…)`, with an `InputStream` |
| `streamFromRemote(remote:stream:…)` | `download(from:to:…)`, with an `OutputStream` |
| `maxBlockSize:` | `bufferSize:` |
| `from: .offset(byte:)` with files | `resume: true`, which continues from the current size of the destination |
| `from: .offset(byte:)` with streams | `startFromFileOffset:` |
| `options:` | `overwrite: true` replaces an existing destination |

`atomic` and `makePath` are as before. An atomic transfer that stops leaves nothing to resume: use `atomic: false` for
transfers you want to continue with `resume: true`.

`copyFile` now throws `SMBFileTransferErrors.remoteFileAlreadyExists(path:)` when the destination exists without
`overwrite: true` and `SMBFileTransferErrors.remotePathIsADirectory(path:)` when the source or destination is a
directory, matching `upload` and `download`.

### Errors, `SMBStatus`, and `SMBMisuseError`

- **Affects:** code matching `SMBError`, `SMBStatus`, or `SMBFileTransferErrors`
- **Compiler error:** yes (and runtime behavior for closed handles)

- `SMBStatus` is now a `RawRepresentable` `struct` (with `SMBStatus.Severity` nested, `isKnown`, `allKnown`, `name`,
  `friendlyName`). Unknown NT status values are represented directly as `SMBStatus(rawValue:)`.
- `SMBError.unknownNTStatus` and `SMBError.unknownPOSIX` are removed — all NT statuses arrive in `.ntStatus`, and all
  POSIX errors arrive in `.posix`.
- `SMBError.InvalidArgumentOperation` is removed; `SMBError.invalidArgument` now takes
  `(_ reason: SMBError.InvalidArgumentReason, operation: String)`.
- `SMBError.operationRequestedAfterConnectionClosed` is split into:
  - `SMBMisuseError` (`.clientUsedAfterClosing`, `.fileUsedAfterClosing`, `.directoryUsedAfterClosing`) when calling an
    operation on an already-closed handle (`assertionFailure` in debug builds, thrown in release builds).
  - `SMBError.connectionClosed` when an in-flight operation (such as a blocking byte-range lock) is interrupted because
    the client was closed while it waited.
- `SMBError` and `SMBFileTransferErrors` conform to `LocalizedError`, `Equatable`, `Hashable`, and
  `CustomStringConvertible`. `SMBError` adds convenience properties `ntStatus`, `isNotFound`, `isAccessDenied`, and
  `isAlreadyExists`.
- `SMBFileTransferErrors` adds `.shortWrite(expected:actual:)`, `.shortRead(expected:actual:)`,
  `.remoteDirectoryNotFound(path:)`, and `.remotePathIsAFile(path:)`.

### Deprecated APIs removed

- **Affects:** code that still uses an API deprecated in 5.4.0
- **Compiler error:** yes

| Removed | Use instead |
|---|---|
| `SMB.Connection.negotiatedDialect`, a `UInt16` | `client.negotiatedDialect` (synchronous `SMBConfiguration.Dialect`; `.rawValue` is the raw revision) |
| `SMB.Configuration.requiresSigning` | `SMBConfiguration.signing` |
| `SMB.Configuration` initializer with `requiresSigning:` | `SMBConfiguration(signing:)` |

### `debugDescription` is removed

- **Affects:** code that calls `debugDescription`, or compares the printed text of a value
- **Compiler error:** only for calls to `debugDescription`

The value types no longer conform to `CustomDebugStringConvertible`. Use `String(describing:)`, or put the value in a
string: Swift then writes its own description.

**Printing or logging an `SMBCredentials` now shows its password.** Its `debugDescription` used to write `<redacted>`
instead. Look for places that log credentials, or a value that holds them, before you update.

`SMBSecurityDescriptor.SID` conforms to `CustomStringConvertible` (`"S-1-1-0"`) with `init?(_ string: String)`.

`SMBError`, `SMBFileTransferErrors`, `SMBMisuseError`, `SMBStatus`, `SMBLocation`, `SMBSecurityDescriptor.SID`, and
`SMBClient.LibraryVersion` provide `description`.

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

The control connection is still yours to close. `close()` used to wait for the checks running over it; now those that
are still running when you close it fail, as checks the server could not answer do. If several caches share a storage
and you relied on `close()` to free the budget, call `removeAll()`.

### Caches receive the stats of files behind links apart

- **Affects:** types that conform to `SMBBlockLevelReadCache`
- **Compiler error:** yes

Opening a file now follows the symbolic links that the server leaves to the client, as Windows does, while
`stat(path:)` shows the link itself. So `SMBBlockLevelReadCache` has a new requirement,
`storeLinkTargetStat(_:path:request:)`, which receives the stats of a file opened through such a link. Compare them with
the version of the blocks you hold for the path, as you do in `storeStat`, but do not answer `retrieveStat` with them. A
cache that wraps another one forwards the call.

## New in 6.0.0

- `SMBClientProtocol`, `SMBFileProtocol`, and `SMBClientWithCache` describe the client and the file, so that you can
  write code against them and replace them in tests. `openDirectory`, `watchDirectory`, and `opLockBreaks` belong to
  `SMBClient` and `SMBFile` alone.
- `SMBClient.listDirectory(path:recursive:followLinks:)` supports recursive directory traversal, which enters the
  directories that symbolic links lead to only with `followLinks: true`, and `SMBDirectory.Entry.path`
  reports each entry's share-relative path.
- `SMBClient.listDirectory(path:matching:)` and `openDirectory(path:matching:)` have the server pick the entries whose
  names match a pattern, such as `*.jpg`.
- `SMBClient.loadFile(path:)` takes one round trip for a file of up to one block (2 MiB by default) instead of three,
  and `listDirectory(path:)` takes one for a directory of up to some thousand entries instead of four.
- `SMBClient.statFile(path:)` and `SMBClient.statDirectory(path:)` check for a file or directory specifically.
- `SMBClient.securityDescriptor(path:)` reads the owner, the group and the access-control list of an item, and
  `accessRights(path:)` returns what the user may do with it.
- `SMBClient.snapshots()` returns the snapshots of a share, and `fork(at:)` opens a client that reads one.
- `SMBClient.canonicalPath(path:)` returns a path the way the server stores it.
- `SMBClient.openFile` can let others rename or delete the file while it is open, or keep them from reading or writing
  it, with `sharing:`. It opens a named stream with `stream:`, and `SMBClient.streams(path:)` lists the streams of an
  item.
- `SMBFile.setSparse(_:)`, `zero(_:)` and `allocatedRanges(in:)` work with files that take no space for their zeros.
- `SMBClient.openFile` follows symbolic links also when it asks for a lease, on servers that leave them to the client.
- Every operation that takes a path follows the symbolic links on it, on servers that leave them to the client, such as
  Windows. `SMBClient.stat(path:)` returns the metadata of such a link itself, and `rename`, `deleteFile` and `delete`
  act on it.
- `SMBClient.upload` and `SMBClient.download` can be called without a progress closure.
- `SMBDirectory` conforms to `Identifiable` and `AsyncSequence`.
- `SMBLocation` conforms to `ExpressibleByStringLiteral` and `LosslessStringConvertible`.
- `SMBURL(_:)` parses `smb://` URLs into an `SMBLocation`, user, share, and optional path.
- `SMBSecurityDescriptor.SID` formats and parses `"S-1-1-0"` strings.
- `SMBStat`, `SMBStat.Timestamp`, `SMBDirectory.Entry`, and `SMBFilesystemStat` have public initializers, and all public
  value types conform to `Hashable`.
- `SwiftSMBAVFoundation.makeAsset` and `makePlayerItem` use `sending` annotations for Swift 6 concurrency ergonomics.
- The minimum iOS version is 15, down from 16 (matching SwiftSFTP 4.0 across all Apple platforms and Android).
