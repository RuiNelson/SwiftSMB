# Connections

Connect to a share, tune how the connection is negotiated, run operations in parallel, keep it alive, and disconnect.

## Overview

A ``SMBClient`` is the handle you do all the work through. This article covers opening one, the options that
change how it is negotiated, and how to share the work across several connections.

All examples assume a server and credentials:

```swift
let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")
```

## Connecting

``SMBClient/init(_:share:credentials:configuration:)`` opens a connection to one share:

```swift
let connection = try await SMBClient(server, share: "Documents", credentials: credentials)
defer { try? await connection.close() }
```

Pass an ``SMBConfiguration`` to change how the connection is negotiated and how it behaves. The sections below cover
the options you are most likely to need.

## Reading a server from a string

`SMBLocation` conforms to `ExpressibleByStringLiteral` and `LosslessStringConvertible`, so you can write a server as a
string literal or parse user input with ``SMBLocation/init(_:)``. The notation is `[domain;]host[:port]`, with IPv6
addresses in brackets:

```swift
let literal: SMBLocation = "RASPBERRYPI.local"

// `serverField` is a String from settings or a form.
if let server = SMBLocation(serverField) {
    print(server.host)
    print(server) // Round-trips back to `[domain;]host[:port]`
}
```

The failable initializer takes a `String` value; given a literal, `SMBLocation("…")` calls the string-literal form,
which never returns `nil`.

To parse a full `smb://` URL into a location, user, share, and optional path, use ``SMBURL/init(_:)``.

## Adjusting command timeouts

Pass ``SMBConfiguration/timeout`` (a `TimeInterval?`, in seconds) when connecting to have `libsmb2` abort operations
that take too long. `nil` or `.infinity` disables command timeouts; zero, negative, and `NaN` values stop the process:

```swift
let connection = try await SMBClient(
    server,
    share: "Documents",
    credentials: credentials,
    configuration: SMBConfiguration(timeout: 30)
)
```

Use ``SMBClient/timeout`` to read or change the timeout for subsequent operations on an existing connection. Assign
`.infinity` to disable command timeouts. For transfers, blocks of data and metadata queries, the timeout is how long the
connection may go without progress, not how long each block may take.

Establishing a connection always has a deadline: the configured timeout when it is finite, otherwise 30 seconds. It
covers the whole connection, from the first address of the server to the share, but not the lookup of the server's name.
When a name has several addresses, such as an IPv6 and an IPv4 one, an address that does not answer does not use the
deadline up: the next one is tried after a moment, and the first to connect is used.

Cancelling the task interrupts ``SMBClient/init(_:share:credentials:configuration:)``, ``SMBClient/fork()`` and
``SMBClient/listShares(_:credentials:configuration:includeHidden:detail:)`` at once, with `CancellationError`:

```swift
let connecting = Task {
    try await SMBClient(server, share: "Documents", credentials: credentials)
}
// The user changed their mind
connecting.cancel()
```

```swift
connection.timeout = 10
connection.timeout = .infinity
```

## Choosing a signing policy

``SMBConfiguration/Signing`` has the same three states for message signing as `Encryption` has for encryption:

- `.automatic` leaves the decision to `libsmb2` and the server. This is the default.
- `.disabled` does not require signing; a server that requires it still gets signed messages.
- `.required` fails unless SMB signing is negotiated.

```swift
let configuration = SMBConfiguration(signing: .required)
```

## Choosing an authentication method

``SMBConfiguration/authentication`` selects `.automatic` (the default) or `.ntlmssp`.

## Choosing an encryption policy

``SMBConfiguration/Encryption`` represents all three `libsmb2` encryption states:

- `.automatic` advertises encryption support and uses it when the server or share requires it. This is the default.
- `.disabled` does not advertise encryption; connections to encryption-only servers or shares fail.
- `.required` fails unless SMB encryption is negotiated.

```swift
let configuration = SMBConfiguration(encryption: .required)
```

## Validating paths

Paths are checked before they are sent to the server. SMB does not tell the client which file system holds a share,
and each one accepts different names: `CON` is a valid directory name on a Mac or a Samba server, but not on NTFS.
``SMBConfiguration/PathValidation`` chooses which rules are checked locally:

- `.smb` checks only the rules of the SMB protocol and lets the server decide the rest. This is the default.
- `.ntfsOverSMB` also rejects names NTFS refuses, such as names ending in a space or a period and reserved device names
  like `CON`, `PRN` or `COM1`.
- `.unixOverSMB` also rejects components longer than 255 bytes in UTF-8, the limit of ext4, APFS and ZFS.

```swift
let configuration = SMBConfiguration(pathValidation: .ntfsOverSMB)
```

The server always has the final word: a stricter level only rejects such names before any request is sent.

## Running operations in parallel

Operations on a connection run one at a time, in the order they were requested. The exceptions are ``SMBClient/stat(path:)``,
``SMBFile/pread(upTo:at:blockSize:)`` and ``SMBFile/pwrite(_:at:blockSize:)``: those requested together, from a task group
for example, are sent together, which saves a round trip for each. Open separate connections to run other operations in
parallel. ``SMBClient/fork()`` opens another connection to the same share, with the same
credentials and configuration:

```swift
let secondConnection = try await connection.fork()
defer { try? await secondConnection.close() }

async let photos = connection.listDirectory(path: "Photos")
async let videos = secondConnection.listDirectory(path: "Videos")
let (photoEntries, videoEntries) = try await (photos, videos)
```

A fork reads and writes in the block sizes the server accepted for the original connection, rather than the configured
`blockSize`, and starts with its current command timeout. A cache attached to the original connection is
attached to the fork too; see <doc:BlockLevelCache#Forks-several-shares-and-closing>.

## Checking the negotiated dialect

``SMBConfiguration/dialect`` controls which dialect to negotiate through ``SMBConfiguration/DialectPreference``:
`.any` (the default), `.atLeast(_:)`, or `.exact(_:)`. With the last two, connecting to a server that
supports no acceptable dialect throws an ``SMBError`` whose ``SMBError/posixCode`` is `EPROTONOSUPPORT`.

``SMBClient/negotiatedDialect`` returns the dialect the server agreed to when connecting as an
``SMBConfiguration/Dialect``. Newer dialects compare as greater:

```swift
print("Connected using \(connection.negotiatedDialect)")
if connection.negotiatedDialect < .smb3_00 {
    print("This connection cannot be encrypted")
}
```

## Identifying the server

``SMBClient/serverGUID`` returns the identifier negotiated with the server as Foundation's native `UUID`:

```swift
let serverID: UUID = connection.serverGUID
```

The SMB GUID wire fields are normalized to the byte order used by `UUID.uuidString`.

``SMBClient/libsmb2Version`` tells which libsmb2 release SwiftSMB is built on, which is useful in bug reports:

```swift
print("libsmb2 \(SMBClient.libsmb2Version)") // libsmb2 7.0.0
```

## Keeping a connection alive

Servers and network equipment close connections that stay quiet for too long. ``SMBClient/startKeepAlive(_:)``
sends an SMB echo while the connection is idle, and tells you when it stops answering:

```swift
let keepAlive = SMBKeepAlive.Configuration(interval: 30, timeout: 1) { [weak connection] problem in
    switch problem {
    case .slow(let roundTrip):
        print("The server answered in \(roundTrip) s")
    case .noResponse, .failed:
        // The connection is most likely broken, and the keep-alive has stopped.
        try? await connection?.close()
    }
}
try connection.startKeepAlive(keepAlive)

// Later:
connection.stopKeepAlive()
```

The callback captures the connection `weak`: the keep-alive holds its callback, so a strong capture would keep the
connection alive, and connected, until the keep-alive stops, and releasing the connection would no longer stop it.

The keep-alive is not part of ``SMBConfiguration`` so that it can be started and stopped while the connection is open.

- **Idle only.** Every operation, from the moment it starts until it finishes, postpones the next echo by a whole
  `interval`, so a connection that is being used sends none. Starting counts as activity.
- **Deadline.** `timeout` (1 second by default) is how long an echo may take to answer, counted from when the echo
  starts running on the connection. It is enforced by SwiftSMB, and is reduced to the connection's command timeout
  (``SMBConfiguration/timeout``, or the value set with ``SMBClient/timeout``) when that is finite. The
  echo is timed on the connection itself, from when it starts until its answer is processed, so a busy thread pool in
  your app does not turn a timely answer into `.noResponse` or `.slow`.
- **Command timeout.** An echo to a server that stopped answering holds the connection until it gives up, and
  without a command timeout libsmb2 would wait for the operating system to drop the TCP connection, with a
  `close()` from the callback stuck behind it. So while the keep-alive runs, a connection with no command timeout
  gets one: `timeout` rounded up to whole seconds (libsmb2 counts whole seconds), so 2.1 s becomes 3 s. It applies to
  **every** operation on the connection, not only to echoes: a single request that takes longer, such as a large block
  over a slow link, fails with ``SMBStatus/ioTimeout``. A blocking ``SMBFile/lock(_:nonBlocking:range:)`` that
  would otherwise wait indefinitely gives up with ``SMBStatus/ioTimeout`` once it expires, after about a second by
  default. On slow connections, or to wait for locks, set a command timeout of your own, finite and long
  enough, before starting the keep-alive, or use non-blocking locks; the keep-alive never changes a timeout that is
  set. ``SMBClient/stopKeepAlive()`` removes the timeout the keep-alive set, unless
  ``SMBClient/timeout`` was assigned meanwhile. It stays when a problem stops the keep-alive, because the
  connection is most likely broken and a `close()` must not wait for TCP to give up, and disconnecting keeps it
  until the connection is gone: to disconnect from the callback, call `close()` without `stopKeepAlive()` first.
  Setting `timeout` to `.infinity` while the keep-alive runs removes that protection, and a later
  `startKeepAlive(_:)` imposes one again. ``SMBClient/fork()`` does not inherit a timeout the keep-alive set: the
  new connection starts with the one you chose.
- **Problems.** The callback receives ``SMBKeepAlive/Problem/slow(roundTrip:)`` when the answer takes longer than
  `slowRoundTrip` (the keep-alive goes on), and ``SMBKeepAlive/Problem/noResponse(timeout:)`` or
  ``SMBKeepAlive/Problem/failed(_:)`` when the connection looks broken. After those two the keep-alive stops once the
  callback returns; it never reconnects, so the callback is the place to disconnect or to connect again. The callback
  is `async`, and the keep-alive waits for it. It runs in a task of its own, so stopping or replacing the keep-alive,
  or disconnecting, from inside it does not cancel the rest of the callback. ``SMBClient/isKeepAliveRunning`` is
  still `true` while the callback for a problem that stops the keep-alive runs. A `slowRoundTrip` at or above the
  deadline never reports `.slow`, since such an answer is `.noResponse`. When the connection's command timeout expires
  first, that is `.noResponse` too. An echo that gets no answer while another operation started on the connection
  reports nothing: that operation meets the problem itself, and the keep-alive tries again after the next idle
  `interval`.
- **Starting again** replaces the running keep-alive. ``SMBClient/isKeepAliveRunning`` tells whether one is running.
  It cannot start once the connection is closed or disconnecting gracefully.
- **Stopping.** ``SMBClient/stopKeepAlive()`` is synchronous and may be called from the callback, as may
  `startKeepAlive(_:)` and `close()`. No callback starts after it returns, but one that was already starting at
  that moment can still run; it does not wait for a callback that is running. Disconnecting, gracefully or not, and
  releasing the connection stop it too. The keep-alive does not keep the connection alive, but a callback that
  captures the connection strongly does until the keep-alive stops.

`interval`, `timeout` and `slowRoundTrip` must be finite and greater than zero; anything else is a programmer error and
traps.

## Disconnecting

``SMBClient/close()`` cancels watchers and closes all file and directory handles before destroying the
connection. Use ``SMBClient/closeGracefully()`` to let operations already in progress finish first, including
multi-block reads, writes, and uploads or downloads:

```swift
try await connection.closeGracefully()
```

Once graceful disconnection starts, new operations report ``SMBMisuseError/clientUsedAfterClosing``.
The nested operations and cleanup needed by an existing operation can still finish. Calling `close()` explicitly
during the wait interrupts those operations.
