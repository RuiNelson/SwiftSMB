# Watching File System Changes

Watch a directory, and optionally its subtree, for added, removed, modified, and renamed items.

## Overview

SMB servers can tell a client when something changes in a directory. SwiftSMB exposes that as an `AsyncSequence`, so
a `for try await` loop is all it takes to react to changes made by other clients.

All examples assume you already have an open ``SMBClient``:

```swift
let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")
let connection = try await SMBClient(server, share: "Documents", credentials: credentials)
defer { try? await connection.close() }
```

## Starting a watcher

``SMBClient/watchDirectory(path:recursive:filter:)`` returns a ``SMBNotifyWatcher``, an `AsyncSequence` of change batches. The watcher is already armed when the method returns, so changes made after that point are reported:

```swift
let watcher = try await connection.watchDirectory(path: "Anna/Inbox")

for try await changes in watcher {
    for change in changes {
        switch change.action {
        case .added:
            print("Added: \(change.name)")
        case .removed:
            print("Removed: \(change.name)")
        case .modified:
            print("Modified: \(change.name)")
        case .renamedOldName:
            print("Renamed from: \(change.name)")
        case .renamedNewName:
            print("Renamed to: \(change.name)")
        default:
            print("Other action on: \(change.name)")
        }
    }
}
print("Watcher stopped")
```

Each element is the batch of changes reported by one SMB notification. The loop ends normally when the watcher is cancelled, and throws when the server or the network reports an error.

If the server can no longer list the individual changes, typically because too many happened at once, the loop throws
``SMBError`` with ``SMBStatus/notifyEnumDir``. Re-read the directory to pick up what changed, then start a new
watcher:

```swift
do {
    for try await changes in watcher {
        handle(changes)
    }
}
catch SMBError.ntStatus(.notifyEnumDir, _, _, _) {
    let entries = try await connection.listDirectory(path: "Inbox")
    rescan(entries)
}
```

## Filtering events

You can restrict the kinds of changes the server reports with ``SMBNotifyWatcher/Filter``:

```swift
let watcher = try await connection.watchDirectory(
    path: "Anna/Inbox",
    filter: [.fileName, .directoryName, .size]
)
```

Available filters:

- ``SMBNotifyWatcher/Filter/fileName``
- ``SMBNotifyWatcher/Filter/directoryName``
- ``SMBNotifyWatcher/Filter/attributes``
- ``SMBNotifyWatcher/Filter/size``
- ``SMBNotifyWatcher/Filter/lastWrite``
- ``SMBNotifyWatcher/Filter/lastAccess``
- ``SMBNotifyWatcher/Filter/creation``
- ``SMBNotifyWatcher/Filter/extendedAttributes``
- ``SMBNotifyWatcher/Filter/security``
- ``SMBNotifyWatcher/Filter/streamName``
- ``SMBNotifyWatcher/Filter/streamSize``
- ``SMBNotifyWatcher/Filter/streamWrite``
- ``SMBNotifyWatcher/Filter/all`` — the default

## Watching recursively

Pass `recursive: true` to watch the entire subtree rooted at the requested directory:

```swift
let watcher = try await connection.watchDirectory(
    path: "Anna",
    recursive: true
)
```

Each change's `name` is relative to the watched directory and uses `/` separators, for example `Inbox/new.txt`.

## Watching in the background

A `for try await` loop suspends until the watcher stops, so run it in its own task when you need to keep doing other work:

```swift
let watchTask = Task {
    for try await changes in watcher {
        print("Received \(changes.count) changes")
    }
}

// Later, when you no longer need notifications:
watchTask.cancel()
```

Cancelling the task that iterates the watcher also cancels the watcher.

## Cancelling a watcher

Call ``SMBNotifyWatcher/cancel()`` when you no longer need notifications. Cancellation is idempotent, returns immediately, and ends the iteration normally:

```swift
watcher.cancel()
```

The watcher also cancels automatically when it is deallocated and nothing is iterating it, but explicit cancellation is recommended so you control the timing.

## Important notes

- Iterate a watcher from one task at a time.
- Change batches that arrive while nothing is iterating are buffered until they are consumed.
- The watcher re-arms itself automatically after each batch of changes, so it runs continuously until cancelled.
- Watches are cancelled automatically when the parent ``SMBClient`` is disconnected or deallocated; iteration then ends normally.
- A watcher checks for replies about every 50 ms without holding its connection, so other operations on the same connection are not delayed noticeably.
