# Getting Started

Add SwiftSMB to your project, list the shares on a server, and read a directory.

## Overview

SwiftSMB is a Swift package with three products. `SwiftSMB` is the core library. `SwiftSMBAVFoundation` and
`SwiftSMBEXIFKit` are optional integrations that you add only if you need them.

### Add the package

Add SwiftSMB to your package dependencies:

```swift
dependencies: [
    .package(url: "https://github.com/RuiNelson/SwiftSMB.git", from: "5.3.0"),
]
```

Then add the products you need to your target:

```swift
.target(
    name: "YourTarget",
    dependencies: [
        .product(name: "SwiftSMB", package: "SwiftSMB"),
        .product(name: "SwiftSMBAVFoundation", package: "SwiftSMB"), // Optional: play media.
        .product(name: "SwiftSMBEXIFKit", package: "SwiftSMB"),      // Optional: image metadata.
    ]
)
```

`SwiftSMBEXIFKit` depends on the `EXIFKit` package trait, which is disabled by default so that packages that don't
use it never resolve or fetch EXIFKit. Enable it on the dependency:

```swift
.package(url: "https://github.com/RuiNelson/SwiftSMB.git", from: "5.3.0", traits: ["EXIFKit"])
```

In Xcode, choose **File ▸ Add Package Dependencies…**, enter the repository URL, and add the products to your target.
Enabling a package trait in Xcode needs Xcode 26.4 or later.

### Supported platforms

SwiftSMB declares support for macOS 12, iOS 16, macCatalyst 15, tvOS 15, visionOS 1, and watchOS 9, and builds for
Linux, Android (aarch64, API 28), and Windows. The package uses Swift tools version 6.4.

`SwiftSMBAVFoundation` needs AVFoundation's resource loader, so it is empty on watchOS, Linux, and Android.

### Your first connection

Every operation that talks to the server is `async`, so call it from an asynchronous context with `try await`:

```swift
import Foundation
import SwiftSMB

let server = SMB.Server(host: "RASPBERRYPI.local") // An IP address or a host name.
let credentials = SMB.Credentials(user: "Anna", password: "1987")

// 1. Discover what the server shares.
let shares = try await SMB.listShares(server: server, credentials: credentials)
print(shares.map(\.name))

// 2. Connect to one of the shares.
let connection = try await SMB.connect(server: server, credentials: credentials, share: "Documents")
defer { try? await connection.disconnect() }

// 3. Work with its files.
for entry in try await connection.listDirectory(at: "Anna/Inbox") {
    print("\(entry.name): \(entry.stat.size) bytes")
}
```

``SMB/listShares(server:credentials:configuration:includeHidden:detail:)`` connects, asks for the disk shares, and
disconnects before returning. ``SMB/connect(server:credentials:share:configuration:)`` opens a ``SMB/Connection`` to one
of them.

### Paths

Paths are relative to the root of the share. They use forward slashes and no leading `/`, whatever the server's
operating system, and the library checks them before they are sent. The root of the share is the empty string, which
is the default for ``SMB/Connection/listDirectory(at:)``.

### Concurrency

The handles are `Sendable` and the library is built with strict concurrency checking. Operations on one
``SMB/Connection`` run one at a time, in the order they were requested; to run work in parallel, open more connections
with ``SMB/Connection/fork()``. Cancelling a task stops the operation it is running, and
long operations such as transfers check for cancellation between blocks.

## Where to go next

- Follow the <doc:SwiftSMB-Tutorials> for a guided, step-by-step introduction.
- Read <doc:Connections> to tune timeouts, encryption, and signing.
- Read <doc:ErrorHandling> to learn what can go wrong and how to react to it.
