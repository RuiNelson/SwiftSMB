# Error Handling

Understand the errors SwiftSMB throws, when it traps, and how to react to failures you can recover from.

## Overview

SwiftSMB separates failures into three tiers:

1. **Runtime failures** are thrown: ``SMBError`` for server, protocol, network, and path validation failures;
   ``SMBFileTransferErrors`` for transfer-level file conditions; and `CancellationError` when a task is cancelled.
2. **API misuse** (using an ``SMBClient``, ``SMBFile``, or ``SMBDirectory`` after it has been closed) stops in a debug
   build with an assertion failure and throws ``SMBMisuseError`` in a release build.
3. **Impossible arguments** (a non-positive block or buffer size, a zero, negative, or `NaN` timeout, a non-`file://`
   URL, or an invalid keep-alive or cache setting) trap with `precondition` in all builds.

### `SMBError`

``SMBError`` conforms to `LocalizedError`, `Equatable`, and `Hashable`. Its cases tell you where the failure came from:

| Case | Meaning |
|---|---|
| ``SMBError/ntStatus(_:posixCode:operation:message:)`` | The server answered with an NT status (``SMBStatus``), whether known by name (such as ``SMBStatus/logonFailure`` or ``SMBStatus/objectNameNotFound``) or unknown (`status.isKnown == false`, raw value preserved in `status.rawValue`). |
| ``SMBError/posix(code:operation:message:)`` | The operating system or `libsmb2` reported an `errno` value, for example when the host can't be reached. |
| ``SMBError/invalidArgument(_:operation:)`` | The library rejected an argument before sending anything, such as an invalid share name, path, lock range, or open flags. |
| ``SMBError/connectionClosed`` | An in-flight operation was interrupted because the connection was closed while it was waiting. |
| ``SMBError/contextCreationFailed`` | `libsmb2` could not allocate a new client context. |
| ``SMBError/unknown(operation:message:)`` | A failure that carries neither an NT status nor a POSIX `errno`. |

### `SMBFileTransferErrors`

Uploads, downloads, server-side copies, and directory creation throw ``SMBFileTransferErrors`` for conditions about the
files themselves: a missing source, an existing destination, a file where a directory was expected (or vice versa), a
short read or write, or a progress closure that returned `false` (``SMBFileTransferErrors/transferCancelled``).

### React to a specific failure

Match the case you can handle, or use the convenience properties ``SMBError/isNotFound``, ``SMBError/isAccessDenied``,
``SMBError/isAlreadyExists``, and ``SMBError/ntStatus``:

```swift
do {
    let data = try await connection.loadFile(path: "Anna/Inbox/report.pdf")
    print("Loaded \(data.count) bytes")
}
catch let error as SMBError where error.isNotFound {
    print("There is no such file")
}
catch let error as SMBError where error.isAccessDenied {
    print("You don't have permission to read it")
}
```

### Check the POSIX code

``SMBError/posixCode`` gives the closest `errno` value for any ``SMBError``, which is handy when your own code already
understands them:

```swift
do {
    try await connection.rename(from: "draft.txt", to: "final.txt")
}
catch let error as SMBError where error.posixCode == EEXIST {
    print("A file with that name already exists")
}
```

### Validation happens locally

Share names and paths are validated before a request is sent, so a bad one throws
``SMBError/invalidArgument(_:operation:)`` without touching the network. How strict that check is depends on
``SMBConfiguration/PathValidation``; see <doc:Connections#Validating-paths>.

### Lost connections and closed handles

When the network drops or the server stops answering, operations fail with a status or `errno` error. Closing a
connection while an operation such as a blocking lock is waiting interrupts it with ``SMBError/connectionClosed``;
calling methods on a client, file, or directory after it has been closed is an ``SMBMisuseError``. Use
``SMBClient/startKeepAlive(_:)`` to find out about a dead connection before an operation meets it; see
<doc:Connections#Keeping-a-connection-alive>.
