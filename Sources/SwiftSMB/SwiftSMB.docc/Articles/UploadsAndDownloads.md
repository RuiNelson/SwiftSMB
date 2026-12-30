# Uploads and Downloads

Transfer files between the local machine and an SMB share, with progress, cancellation, and atomic replacement.

## Overview

The transfer methods overlap local disk I/O with the network, report progress after each block, and can be stopped by
cancelling the task or by returning `false` from the progress closure.

All examples assume you already have an open ``SMBClient``:

```swift
let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")
let connection = try await SMBClient(server, share: "Documents", credentials: credentials)
defer { try? await connection.close() }
```

## Uploading a local file

``SMBClient/upload(from:to:resume:overwrite:atomic:makePath:bufferSize:continuation:)`` copies a local file to the
share. By default it stages the upload through a temporary remote file and renames it into place when the transfer
succeeds, so the destination path never contains a partial file:

```swift
let localURL = URL(fileURLWithPath: "/Users/Anna/Desktop/report.pdf")

try await connection.upload(
    from: localURL,
    to: "Anna/Inbox/report.pdf"
) { completed, total, blockSize, elapsed in
    let speed = Double(blockSize) / elapsed
    print("Uploaded \(completed) of \(total) bytes at \(round(speed / 1024.0)) kiB/s")
    return true
}
```

The closure is an ``SMBClient/TransferProgress``. It receives the bytes transferred so far, the total, the size of the
block just transferred, and the seconds since the previous call, and it may use `await`: the transfer waits for it
before the next block. If you don't need progress updates, you can omit the trailing closure.

You can also pass a preferred buffer size. An explicit value overrides the client's configured or default block size;
values above the server maximum are clamped automatically:

```swift
try await connection.upload(
    from: localURL,
    to: "Anna/Inbox/report.pdf",
    bufferSize: 256 * 1024
)
```

## Downloading a remote file

``SMBClient/download(from:to:resume:overwrite:atomic:bufferSize:continuation:)`` copies a file from the share to
local storage. The download is written to a temporary local file first and moved into place after the transfer succeeds:

```swift
let localURL = URL(fileURLWithPath: "/Users/Anna/Downloads/report.pdf")

try await connection.download(
    from: "Anna/Inbox/report.pdf",
    to: localURL
) { completed, total, _, _ in
    print("Downloaded \(completed) of \(total) bytes")
    return true
}
```

Uploads and downloads transfer the source length reported when the operation starts. Bytes appended afterwards are
excluded. If the source becomes shorter before the expected bytes have been read, the operation throws; an atomic
transfer keeps the previous destination and removes its temporary file. Uploads through local symbolic links use the
target file's length.

## Replacing an existing file

A transfer refuses a destination that already exists: an upload throws
``SMBFileTransferErrors/remoteFileAlreadyExists(path:)`` and a download
``SMBFileTransferErrors/localFileAlreadyExists(path:)``, also when the file appears while the transfer runs. Pass
`overwrite: true` to replace it:

```swift
try await connection.upload(
    from: localURL,
    to: "Anna/Inbox/report.pdf",
    overwrite: true
) { _, _, _, _ in true }
```

An atomic transfer replaces the old file only once the new one is complete. An upload has the server do it in one step,
so there is always a file at the destination, although Samba can, rarely, tell a client that opens it at that very
moment that it is missing. When the server refuses, usually because a client has the old file open, the upload moves the
old file out of the way first, and other clients may find it missing for a moment. If that fails too, the upload throws
and leaves the old file in place.

A local symbolic link at the destination of a download counts as an existing file, even if it leads nowhere. With
`overwrite: true`, an atomic download replaces the link itself, and one with `atomic: false` writes to the link's target,
which it creates if needed. If the target can't be created, the link is replaced once the download is complete.

## Stopping and resuming a transfer

Return `false` from the progress closure to stop a transfer, which then throws
``SMBFileTransferErrors/transferCancelled``. Cancelling the task that runs it stops it between blocks too, and throws
`CancellationError`. Either way, an atomic transfer removes its temporary file and leaves nothing to resume.

Pass `atomic: false` to write straight to the destination instead. A transfer that fails or is stopped then leaves the
partial file there, and `resume: true` continues from its current size:

```swift
try await connection.upload(
    from: localURL,
    to: "Backups/archive.zip",
    resume: true,
    atomic: false
) { _, _, _, _ in true }
```

When there is nothing to resume, `resume` changes nothing, so the same call starts and continues a transfer. The existing
bytes are taken for the start of the source without being checked; use
``SMBClient/compareFiles(local:remote:scan:maximumBlockSize:minimumCoverage:)`` when that may not hold.

## Streaming to and from the share

``SMBClient/upload(from:to:length:startFromFileOffset:overwrite:atomic:makePath:bufferSize:continuation:)``
uploads the contents of an `InputStream`, and
``SMBClient/download(from:to:startFromFileOffset:bufferSize:continuation:)`` downloads a remote file into an
`OutputStream`. They work like the transfers of files, without a local file in between:

```swift
let payload = Data("Hello, SMB!".utf8)
let input = InputStream(data: payload)

try await connection.upload(
    from: input,
    to: "Anna/Inbox/hello.txt",
    length: FileSize(payload.count)
) { completed, total, _, _ in
    print("Uploaded \(completed) of \(total) bytes")
    return true
}

let output = OutputStream.toMemory()

try await connection.download(from: "Anna/Inbox/hello.txt", to: output) { completed, total, _, _ in
    print("Downloaded \(completed) of \(total) bytes")
    return true
}

let downloaded = output.property(forKey: .dataWrittenToMemoryStreamKey) as? Data
output.close()
```

Both methods open a stream that isn't open yet and never close it, so you can keep using it afterwards; close it when
you're done.

- **Uploads** read until the end of the stream when you leave out `length`, and then report the bytes uploaded so far as
  the total. With `length`, the upload stops after that many bytes and leaves the rest of the stream unread; a stream
  that ends sooner fails the upload. Uploads are atomic by default, refuse an existing file unless you pass
  `overwrite: true`, and resume with `startFromFileOffset`, the number of bytes already on the share: the stream supplies
  the bytes that follow them, and replaces anything the remote file holds past that offset.
- **Downloads** write bytes to the stream as they arrive, so a download that is stopped or fails leaves the bytes received so
  far in the stream.

## Loading a file into memory

If the file is small enough to fit in memory, ``SMBClient/loadFile(path:blockSize:)`` reads the entire file in one call:

```swift
let data = try await connection.loadFile(path: "Anna/Inbox/report.pdf")
print("Loaded \(data.count) bytes")
```

## Writing to a file from memory

``SMBClient/dumpToFile(_:path:flags:blockSize:)`` writes a `Data` value to a share path. By default it creates the file if needed and truncates any existing content:

```swift
let payload = Data("Hello, SMB!".utf8)
try await connection.dumpToFile(payload, path: "greeting.txt")
```

You can control how the file is opened with ``SMBFile/OpenFlags``:

```swift
// Append instead of replacing
try await connection.dumpToFile(
    payload,
    path: "log.txt",
    flags: [.write, .create, .append]
)
```

When multiple connections append to the same file, coordinate their writes with an exclusive file lock; append does
not acquire locks automatically.

## Choosing a block size

Data moves in blocks of 2 MiB by default, several of them on their way at a time (up to 16 MiB), so a transfer to a
distant server doesn't wait a round trip for each block. The number adapts to the speed of the connection. An upload with
`atomic: false`, `dumpToFile` and ``SMBFile/write(_:blockSize:)`` are the exception: they send each block once the
previous one was acknowledged, so that a partial file never has holes and its size always tells where to resume.

Both upload and download accept an optional `bufferSize`, and `loadFile` / `dumpToFile` / `SMBFile` I/O accept an
optional `blockSize`. Values above the server's negotiated maximum are clamped automatically, and
``SMBClient/acceptedReadBlockSize`` / ``SMBClient/acceptedWriteBlockSize`` report the effective block sizes negotiated
for the connection:

```swift
let blockSize = connection.acceptedReadBlockSize
let data = try await connection.loadFile(path: "big.bin", blockSize: blockSize)
```
