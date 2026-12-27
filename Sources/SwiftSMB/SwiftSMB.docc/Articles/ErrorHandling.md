# Error Handling

Understand the errors SwiftSMB throws and react to the ones you can recover from.

## Overview

Failures of the server and the connection are ``SMBError`` values. Its cases tell you where the failure came from, so you
can decide whether to retry, ask the user for different credentials, or give up.

| Case | Meaning |
|---|---|
| ``SMBError/ntStatus(_:posixCode:operation:message:)`` | The server answered with an NT status the library knows, such as ``SMBStatus/logonFailure`` or ``SMBStatus/objectNameNotFound``. |
| ``SMBError/unknownNTStatus(rawValue:posixCode:operation:message:)`` | The server answered with a status the library does not name. The raw value is kept. |
| ``SMBError/posix(code:operation:message:)`` | The operating system or `libsmb2` reported an `errno` value, for example when the host can't be reached. |
| ``SMBError/invalidArgument(cause:onOperation:)`` | The library rejected an argument before sending anything, such as an invalid share name or path. |
| ``SMBError/operationRequestedAfterConnectionClosed`` | The connection was already disconnected. |

Cancellation is not an ``SMBError``: cancelling the task that runs an operation makes it throw `CancellationError`.

Uploads, downloads, and copies also throw ``SMBFileTransferErrors``, for what is about the files themselves: a source that
is missing, a destination that already exists, or a progress closure that asked to stop.

### React to a specific failure

Match the case you can handle and let everything else propagate:

```swift
do {
    let data = try await connection.loadFile(path: "Anna/Inbox/report.pdf")
    print("Loaded \(data.count) bytes")
}
catch SMBError.ntStatus(.objectNameNotFound, _, _, _) {
    print("There is no such file")
}
catch SMBError.ntStatus(.accessDenied, _, _, _) {
    print("You don't have permission to read it")
}
```

### Check the POSIX code

``SMBError/posixCode`` gives the closest `errno` value for any error, which is handy when your own code already
understands them:

```swift
do {
    try await connection.createDirectory(path: "Backups")
}
catch let error as SMBError where error.posixCode == EEXIST {
    print("It already exists")
}
```

### Validation happens locally

Share names and paths are validated before a request is sent, so a bad one throws
``SMBError/invalidArgument(cause:onOperation:)`` without touching the network. How strict that check is depends on
``SMBConfiguration/PathValidation``; see <doc:Connections#Validating-paths>.

### Lost connections

When the network drops or the server stops answering, operations fail with a status or `errno` error and later calls
fail with ``SMBError/operationRequestedAfterConnectionClosed`` once the connection has been disconnected. Use
``SMBClient/startKeepAlive(_:)`` to find out about a dead connection before an operation meets it; see
<doc:Connections#Keeping-a-connection-alive>.
