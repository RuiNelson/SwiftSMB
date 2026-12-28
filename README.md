# SwiftSMB

[![License](https://img.shields.io/github/license/RuiNelson/SwiftSMB)](LICENSE)
![Swift 6.4+](https://img.shields.io/badge/Swift-6.4%2B-orange?style=flat)

[![macOS](https://img.shields.io/badge/macOS-12+-lightgrey?logo=apple&logoColor=white)](Package.swift)
[![iOS](https://img.shields.io/badge/iOS-15+-lightgrey?logo=apple&logoColor=white)](Package.swift)
[![visionOS](https://img.shields.io/badge/visionOS-1+-lightgrey?logo=apple&logoColor=white)](Package.swift)
[![watchOS](https://img.shields.io/badge/watchOS-9+-lightgrey?logo=apple&logoColor=white)](Package.swift)
[![tvOS](https://img.shields.io/badge/tvOS-15+-lightgrey?logo=apple&logoColor=white)](Package.swift)
[![Linux](https://img.shields.io/badge/Linux-supported-lightgrey?logo=linux&logoColor=white)](Scripts/LinuxBuild/build.sh)
[![Android](https://img.shields.io/badge/Android-28+-lightgrey?logo=android&logoColor=white)](Scripts/AndroidBuild/build.sh)
[![Windows](https://img.shields.io/badge/Windows-supported-lightgrey?logo=data:image/svg%2Bxml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCI%2BPHBhdGggZmlsbD0id2hpdGUiIGQ9Ik0wIDBoMTEuNHYxMS40SDB6TTEyLjYgMEgyNHYxMS40SDEyLjZ6TTAgMTIuNmgxMS40VjI0SDB6TTEyLjYgMTIuNkgyNFYyNEgxMi42eiIvPjwvc3ZnPg%3D%3D)](.github/workflows/ci.yml)

[![Swift Package Manager](https://img.shields.io/badge/SPM-supported-orange.svg)](https://swift.org/package-manager/)
[![Release](https://img.shields.io/github/v/release/RuiNelson/SwiftSMB)](https://github.com/RuiNelson/SwiftSMB/releases)
[![CI](https://github.com/RuiNelson/SwiftSMB/actions/workflows/ci.yml/badge.svg)](https://github.com/RuiNelson/SwiftSMB/actions/workflows/ci.yml)

![SwiftSMB Banner](Sources/SwiftSMB/SwiftSMB.docc/Resources/banner.svg)

SwiftSMB is a Swift Package Manager library for talking to SMB2 and SMB3 file shares from Swift. It wraps the proven [`libsmb2`](https://github.com/sahlberg/libsmb2) client library in a Swift-first API with typed configuration, friendly path handling, file and directory handles, share discovery, metadata operations, and convenience helpers for common upload and download workflows.

Use it when your app or service needs to browse Windows, Samba, NAS, or other SMB-compatible shares without shelling out to system tools.

**[Read the documentation](https://ruinelson.github.io/SwiftSMB/documentation/swiftsmb/)** for the guides and the API reference, or follow the **[tutorials](https://ruinelson.github.io/SwiftSMB/tutorials/swiftsmb-tutorials/)** to learn it step by step.

## Cookbook

A quick tour of what SwiftSMB can do. Every operation that talks to the server is `async`, so call them from an
asynchronous context with `try await`:

```swift
import Foundation
import SwiftSMB

let server = SMBLocation(host: "RASPBERRYPI.local") // IP or hostname
let credentials = SMBCredentials(user: "Anna", password: "1987")
```

### Listing shares

`SMBClient.listShares(_:credentials:...)` connects to the server, asks it for its disk shares, and disconnects before returning:

```swift
let shares = try await SMBClient.listShares(
    server,
    credentials: credentials
)

for share in shares {
    print(share.name)
}
```

By default, hidden shares are filtered out. Pass `includeHidden: true` if you need to inspect them too.

### Connecting to a share

Use one of the returned share names to connect. A client that exists is connected:

```swift
let connection = try await SMBClient(
    server,
    share: "Documents",
    credentials: credentials
)
defer { try? await connection.close() }
```

To set timeouts or encryption, or to run operations in parallel, see [Connections](https://ruinelson.github.io/SwiftSMB/documentation/swiftsmb/connections).

### Listing a directory

`listDirectory(path:recursive:followLinks:)` returns an array with the entries in a directory (excluding `.` and `..`):

```swift
let entries = try await connection.listDirectory(path: "Anna/Inbox")
let reports = try await connection.listDirectory(path: "Anna/Inbox", matching: "*.pdf")
```

Paths use forward slashes and are relative to the root of the share, without a leading `/`.

### Uploading a file

`upload(from:to:...)` copies a local file to the connected share. It creates missing parent directories and, by default, stages the upload through a temporary remote file before renaming it into place:

```swift
let localURL = URL(fileURLWithPath: "/Users/Anna/Desktop/report.pdf")

try await connection.upload(
    from: localURL,
    to: "Anna/Inbox/report.pdf"
) { completed, total, _, _ in
    print("Uploaded \(completed) of \(total) bytes")
    return true
}
```

### Downloading a file

`download(from:to:...)` copies a file from the connected share to local storage. The download is written to a temporary local file first and then moved into place after the transfer succeeds:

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

The last two progress arguments are the size of the latest block and the seconds since the previous call. The closure may
use `await`, for example to report progress to an actor. Return `false` from it to stop the transfer, which then throws
`SMBFileTransferErrors.transferCancelled`. Cancelling the task that runs the transfer stops it too, and throws
`CancellationError`.

A transfer refuses a destination that already exists. Pass `overwrite: true` to replace it, or `resume: true` to continue
an interrupted transfer.

To transfer without a local file, pass an `InputStream` to `upload` or an `OutputStream` to `download`. See
[Uploads and Downloads](https://ruinelson.github.io/SwiftSMB/documentation/swiftsmb/uploadsanddownloads#Streaming-to-and-from-the-share).

### Playing videos with AVPlayer

The `SwiftSMBAVFoundation` product streams media files from the share into AVFoundation, reading only the byte ranges
the player asks for:

```swift
import AVFoundation
import SwiftSMBAVFoundation

let player = AVPlayer(playerItem: connection.makePlayerItem(path: "Videos/holiday.mp4"))
player.play()
```

See [Playing media with AVFoundation](https://ruinelson.github.io/SwiftSMB/documentation/swiftsmbavfoundation/playingmedia).

### Reading and editing image metadata

With the package's `EXIFKit` trait enabled, the `SwiftSMBEXIFKit` product reads the EXIF of images on the share with
[EXIFKit](https://github.com/RuiNelson/EXIFKit), fetching only the byte ranges that hold metadata instead of the whole
image:

```swift
import SwiftSMBEXIFKit // Re-exports EXIFKit.
import UIKit

let metadata = try await connection.imageMetadata(path: "Photos/IMG_0001.JPG")
print(metadata.make, metadata.dateTimeOriginal)

if let data = try await metadata.readThumbnail(), let thumbnail = UIImage(data: data) {
    imageView.image = thumbnail
}
```

To edit or remove metadata, see [Reading and editing image metadata](https://ruinelson.github.io/SwiftSMB/documentation/swiftsmbexifkit/readingandeditingimagemetadata).

### Caching what you read

An optional block-level cache keeps what a connection reads from the share so that reading it again costs nothing.
Attach an `SMBReferenceCache` and files, transfers, streams, `compareFiles`, and the AVFoundation and EXIFKit
integrations read through it:

```swift
let cache = SMBReferenceCache(configuration: .init()) // Up to 256 MiB in memory.
connection.attachCache(cache)
```

You can choose the memory budget, check cached files against the server, match paths without regard to case, replace
the storage backend, or plug in a cache of your own. See [Block-Level Cache](https://ruinelson.github.io/SwiftSMB/documentation/swiftsmb/blocklevelcache).

### More guides

The [documentation](https://ruinelson.github.io/SwiftSMB/documentation/swiftsmb/) has an article for each of these, and a set of
[step-by-step tutorials](https://ruinelson.github.io/SwiftSMB/tutorials/swiftsmb-tutorials/):

- [Getting Started](https://ruinelson.github.io/SwiftSMB/documentation/swiftsmb/gettingstarted)
- [Connections](https://ruinelson.github.io/SwiftSMB/documentation/swiftsmb/connections): timeouts, encryption, path validation, and running operations in parallel
- [File Management](https://ruinelson.github.io/SwiftSMB/documentation/swiftsmb/filemanagement)
- [Uploads and Downloads](https://ruinelson.github.io/SwiftSMB/documentation/swiftsmb/uploadsanddownloads)
- [Working with file handles and directory handles](https://ruinelson.github.io/SwiftSMB/documentation/swiftsmb/fileanddirectoryhandles)
- [Changing File Properties](https://ruinelson.github.io/SwiftSMB/documentation/swiftsmb/fileproperties)
- [Watching file system changes](https://ruinelson.github.io/SwiftSMB/documentation/swiftsmb/watchingfilesystemchanges)
- [Playing media with AVFoundation](https://ruinelson.github.io/SwiftSMB/documentation/swiftsmbavfoundation/playingmedia)
- [Reading and editing image metadata](https://ruinelson.github.io/SwiftSMB/documentation/swiftsmbexifkit/readingandeditingimagemetadata)
- [Block-Level Cache](https://ruinelson.github.io/SwiftSMB/documentation/swiftsmb/blocklevelcache)
- [Error Handling](https://ruinelson.github.io/SwiftSMB/documentation/swiftsmb/errorhandling)

## Adding this package to your Project

### Swift Package Manager (Package.swift)

Add SwiftSMB to your package dependencies:

```swift
dependencies: [
    .package(url: "https://github.com/RuiNelson/SwiftSMB.git", from: "6.0.0"),
]
```

Then add `SwiftSMB` to the target that uses it:

```swift
.target(
    name: "YourTarget",
    dependencies: [
        .product(name: "SwiftSMB", package: "SwiftSMB"),
    ]
)
```

To play media with AVFoundation, also add `.product(name: "SwiftSMBAVFoundation", package: "SwiftSMB")`.

To read and edit image metadata, enable the `EXIFKit` trait and also add
`.product(name: "SwiftSMBEXIFKit", package: "SwiftSMB")`:

```swift
dependencies: [
    .package(url: "https://github.com/RuiNelson/SwiftSMB.git", from: "6.0.0", traits: ["EXIFKit"]),
]
```

The trait is disabled by default, so packages that don't enable it never resolve or fetch EXIFKit; without it, the
`SwiftSMBEXIFKit` module is empty.

SwiftSMB currently declares support for macOS 12+, iOS 15+, macCatalyst 15+, tvOS 15+, visionOS 1+, and watchOS 9+. It also builds for Linux, Android (aarch64, API 28+), and Windows. The package uses Swift tools version 6.4.

### Xcode Project

1. Open your project in Xcode.
2. Choose **File -> Add Package Dependencies...**.
3. Enter `https://github.com/RuiNelson/SwiftSMB.git`.
4. Choose the version rule you want to use.
5. Add the `SwiftSMB` product to your app or framework target.
6. Import the library where you need it:

```swift
import SwiftSMB
```

For image metadata, also add the `SwiftSMBEXIFKit` product and enable the package's `EXIFKit` trait (Xcode 26.4 or
later).

## Building

### Command Line

Just enter:

```bash
swift build --traits EXIFKit
```

The `EXIFKit` trait builds the EXIFKit integration; without it, `SwiftSMBEXIFKit` and its tests compile empty.

Some tests are integration tests and expect the Docker-based Samba test server to be running:

```bash
docker ps --filter ancestor=swiftsmb-test-server # Is it already running?
source TestServer/up.sh
swift test --traits EXIFKit
```

### Documentation

The documentation is built with DocC from the catalogs in `Sources/*/*.docc`, and published at
[ruinelson.github.io/SwiftSMB](https://ruinelson.github.io/SwiftSMB/) by `.github/workflows/docs.yml`. To build the same website locally and read it
in a browser:

```bash
HOSTING_BASE_PATH= ./build-docs.sh .build/docs
python3 -m http.server 8000 --directory .build/docs
```

Then open <http://localhost:8000/documentation/swiftsmb/>.

## Licensing

SwiftSMB is distributed under the Apache License, version 2.0. A copy of the license is included in [LICENSE](LICENSE).

The bundled libsmb2 sources are SwiftSMB's own fork, [`libsmb2-SwiftSMB`](https://github.com/RuiNelson/libsmb2-SwiftSMB) (a fork of [`sahlberg/libsmb2`](https://github.com/sahlberg/libsmb2), its changes listed in the fork's `MODS.md`). They keep libsmb2's license, the GNU Lesser General Public License, version 2.1. The fork also contains unmodified code from [BearSSL](https://bearssl.org) (AES-GCM and AES-256 where the platform has no faster implementation), under the MIT license; its notice is kept in `lib/bearssl/upstream/LICENSE.txt` of the fork. On Linux the library can use the system's OpenSSL for AES-GCM if there is one; it loads it at run time and does not link or include it. If you distribute an app or product that links with SwiftSMB/libsmb2, make sure you preserve license notices, provide access to the LGPL-covered `libsmb2` source, and allow users to replace or relink the LGPL-covered library as required by that license.

To help with that last requirement, `Package.swift` declares `libsmb2` as a dynamic library product (`.library(name: "libsmb2", type: .dynamic, ...)`), so the LGPL-covered code is linked dynamically and ships as a separate, replaceable binary instead of being statically absorbed into your app.

This section is only a project summary, not legal advice. Review the Apache 2.0, LGPL v2.1 and MIT terms for your distribution model.

[![Swift 6.4](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2FRuiNelson%2FSwiftSMB%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/RuiNelson/SwiftSMB)
[![iOS | macOS | visionOS | tvOS | watchOS | Linux | Android](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2FRuiNelson%2FSwiftSMB%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/RuiNelson/SwiftSMB)