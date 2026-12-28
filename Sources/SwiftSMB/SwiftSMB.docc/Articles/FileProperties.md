# Changing File Properties

Read and modify the timestamps, Windows attributes, and node type of files on an SMB share.

All examples assume you already have an open ``SMBClient``:

```swift
let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")
let connection = try await SMBClient(server, share: "Documents", credentials: credentials)
defer { try? await connection.close() }
```

## Reading file attributes

``SMBClient/attributes(path:)`` returns the SMB file attributes for a path:

```swift
let attrs = try await connection.attributes(path: "Anna/Inbox/report.pdf")

if attrs.contains(.hidden) {
    print("File is hidden")
}

if attrs.contains(.readOnly) {
    print("File is read-only")
}

if attrs.contains(.archive) {
    print("Archive bit is set")
}
```

Available attributes include:

- ``SMBStat/Attributes/readOnly``
- ``SMBStat/Attributes/hidden``
- ``SMBStat/Attributes/system``
- ``SMBStat/Attributes/directory``
- ``SMBStat/Attributes/archive``
- ``SMBStat/Attributes/normal``
- ``SMBStat/Attributes/temporary``
- ``SMBStat/Attributes/sparseFile``
- ``SMBStat/Attributes/reparsePoint``
- ``SMBStat/Attributes/compressed``
- ``SMBStat/Attributes/offline``
- ``SMBStat/Attributes/notContentIndexed``
- ``SMBStat/Attributes/encrypted``

## Changing file attributes

``SMBClient/changeAttributes(path:_:)`` lets you modify attributes while preserving the ones you do not touch:

```swift
// Make a file hidden and read-only
try await connection.changeAttributes(path: "report.pdf") { attrs in
    attrs.union([.hidden, .readOnly])
}

// Remove the hidden flag
try await connection.changeAttributes(path: "report.pdf") { attrs in
    attrs.subtracting(.hidden)
}

// Toggle the archive flag
try await connection.changeAttributes(path: "report.pdf") { attrs in
    attrs.symmetricDifference(.archive)
}
```

The closure receives the current attributes and must return the new set.

## Changing timestamps

``SMBClient/changeDate(path:creation:modification:change:access:)`` updates one or more timestamps. Omitted timestamps are left unchanged:

```swift
let now = Date()

// Update only the modification time
try await connection.changeDate(path: "report.pdf", modification: now)

// Update creation and last-access time
try await connection.changeDate(
    path: "report.pdf",
    creation: now,
    access: now
)

// Touch all timestamps
try await connection.changeDate(
    path: "report.pdf",
    creation: now,
    modification: now,
    change: now,
    access: now
)
```

## Reading timestamps

Use ``SMBClient/stat(path:)`` to read the current metadata. Each timestamp is an ``SMBStat/Timestamp`` holding exact
whole seconds and nanoseconds, down to the 100 nanoseconds that servers count in, alongside a ``SMBStat/Timestamp/date``
value:

```swift
if let info = try await connection.stat(path: "report.pdf") {
    print("Created:      \(info.creationTime.date)")
    print("Modified:     \(info.modificationTime.date)")
    print("Accessed:     \(info.accessTime.date)")
    print("Meta changed: \(info.changeTime.date)")
}
```

Timestamps before 1970-01-01 have negative ``SMBStat/Timestamp/seconds``. The zero timestamp some servers report for an
unknown time reads back as 1601-01-01, the first date SMB can express.

## Reading the node type and attributes

The same ``SMBStat`` value reports the kind of node and the raw Windows attributes:

```swift
if let info = try await connection.stat(path: "report.pdf") {
    switch info.type {
    case .file: print("Regular file")
    case .directory: print("Directory")
    case .link: print("Symbolic link")
    case .fifo, .characterDevice, .blockDevice, .socket: print("Special file created by WSL")
    case let .unknown(raw): print("Unrecognized node type \(raw)")
    }

    if info.attributes.contains(.reparsePoint), let tag = info.reparseTag {
        print("Reparse point with tag 0x\(String(tag, radix: 16))")
    }
}
```

``SMBStat/reparseTag`` is `nil` for items that are not reparse points and for servers that do not report the tag.
The special file types are only reported for the reparse points that WSL uses to store them on a Windows filesystem.
