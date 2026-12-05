# Error Handling

Understand the errors SwiftSMB throws and react to the ones you can recover from.

## Overview

Every failure that comes from the library is an ``SMB/Error``. Its cases tell you where the failure came from, so you
can decide whether to retry, ask the user for different credentials, or give up.

| Case | Meaning |
|---|---|
| ``SMB/Error/ntStatus(_:posixCode:operation:message:)`` | The server answered with an NT status the library knows, such as ``SMB/SMBStatus/logonFailure`` or ``SMB/SMBStatus/objectNameNotFound``. |
| ``SMB/Error/unknownNTStatus(rawValue:posixCode:operation:message:)`` | The server answered with a status the library does not name. The raw value is kept. |
| ``SMB/Error/posix(code:operation:message:)`` | The operating system or `libsmb2` reported an `errno` value, for example when the host can't be reached. |
| ``SMB/Error/invalidArgument(cause:onOperation:)`` | The library rejected an argument before sending anything, such as an invalid share name or path. |
| ``SMB/Error/operationRequestedAfterConnectionClosed`` | The connection was already disconnected. |

Cancellation is not an ``SMB/Error``: cancelling the task that runs an operation makes it throw `CancellationError`.

### React to a specific failure

Match the case you can handle and let everything else propagate:

```swift
do {
    let data = try await connection.loadFile(at: "Anna/Inbox/report.pdf")
    print("Loaded \(data.count) bytes")
}
catch SMB.Error.ntStatus(.objectNameNotFound, _, _, _) {
    print("There is no such file")
}
catch SMB.Error.ntStatus(.accessDenied, _, _, _) {
    print("You don't have permission to read it")
}
```

### Check the POSIX code

``SMB/Error/posixCode`` gives the closest `errno` value for any error, which is handy when your own code already
understands them:

```swift
do {
    try await connection.makeDirectory(at: "Backups")
}
catch let error as SMB.Error where error.posixCode == EEXIST {
    print("It already exists")
}
```

### Validation happens locally

Share names and paths are validated before a request is sent, so a bad one throws
``SMB/Error/invalidArgument(cause:onOperation:)`` without touching the network. How strict that check is depends on
``SMB/Configuration/PathValidation``; see <doc:Connections#Validating-paths>.

### Lost connections

When the network drops or the server stops answering, operations fail with a status or `errno` error and later calls
fail with ``SMB/Error/operationRequestedAfterConnectionClosed`` once the connection has been disconnected. Use
``SMB/Connection/startKeepAlive(_:)`` to find out about a dead connection before an operation meets it; see
<doc:Connections#Keeping-a-connection-alive>.
