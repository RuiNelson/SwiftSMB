# Playing Media with AVFoundation

Stream audio and video files from an SMB share into `AVPlayer`, without downloading them first.

## Overview

The `SwiftSMBAVFoundation` product streams audio and video files from an SMB share into AVFoundation, so you can play
them with `AVPlayer` without downloading them first. Playback starts as soon as AVFoundation has the bytes it needs, and
seeking only fetches the ranges around the new position. For a guided walk-through, follow the “Playing media from a share with AVFoundation” tutorial in the SwiftSMB tutorials.

It is available on macOS 12+, iOS 15+, macCatalyst 15+, tvOS 15+, and visionOS 1+. On watchOS, Linux, and Android the
module builds empty, because AVFoundation's resource loader isn't available there.

## Adding the product

Add `SwiftSMBAVFoundation` next to `SwiftSMB` in your target:

```swift
.target(
    name: "YourTarget",
    dependencies: [
        .product(name: "SwiftSMB", package: "SwiftSMB"),
        .product(name: "SwiftSMBAVFoundation", package: "SwiftSMB"),
    ]
)
```

All examples assume you already have an open `SMBClient`:

```swift
import AVFoundation
import SwiftSMB
import SwiftSMBAVFoundation

let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")
let connection = try await SMBClient(server, share: "Documents", credentials: credentials)
```

## Playing a file

`makePlayerItem(path:)` returns an `AVPlayerItem` backed by the SMB file:

```swift
let player = AVPlayer(playerItem: connection.makePlayerItem(path: "Videos/holiday.mp4"))
player.play()
```

In SwiftUI, hand the player to `VideoPlayer`:

```swift
VideoPlayer(player: player)
```

## Working with the asset

`makeAsset(path:)` returns the underlying `AVURLAsset`, for anything else AVFoundation does with assets, such as loading
properties, generating thumbnails, or reading samples:

```swift
let asset = connection.makeAsset(path: "Videos/holiday.mp4")
let duration = try await asset.load(.duration)

let generator = AVAssetImageGenerator(asset: asset)
let (thumbnail, _) = try await generator.image(at: .zero)
```

Pass `options` to forward `AVURLAsset` options, for example
`[AVURLAssetPreferPreciseDurationAndTimingKey: true]`.

## Content type

AVFoundation needs to know the file's format. SwiftSMB infers it from the path's extension. For files without an
extension, or with one that doesn't match their contents, pass it explicitly:

```swift
let item = connection.makePlayerItem(path: "Videos/holiday", contentType: .mpeg4Movie)
```

When the path has no extension, or one with no registered type, `.movie` is used.

## Connection lifetime and errors

The asset reads through the connection you created it from and keeps it alive for as long as the asset exists. Keep the
connection connected while playing: after `close()`, further reads fail.

While the asset is alive, it keeps the file open on the server, so other clients can't delete or rename it until
the asset is released. Releasing the asset, or the player item that holds it, stops the reads still in progress, even
those AVFoundation never cancels, and then closes the file.

Creating the asset doesn't reach the server. Problems such as a missing file, missing permissions, or a lost connection
show up the way AVFoundation reports any loading failure: `asset.load(_:)` throws, and the player item's `status`
becomes `.failed`. AVFoundation reports its own error and keeps only a POSIX code from the SMB error,
`SMBError.posixCode`, as its underlying `NSPOSIXErrorDomain` error: `ENOENT` for a missing file, `EACCES` for missing
permissions, and `ENOTCONN` after `close()`.

```swift
let item = connection.makePlayerItem(path: "Videos/holiday.mp4")
// Keep the observation alive for as long as you need it.
let observation = item.observe(\.status) { item, _ in
    guard item.status == .failed, let error = item.error as NSError? else { return }
    let posixError = error.userInfo[NSUnderlyingErrorKey] as? NSError
    if posixError?.domain == NSPOSIXErrorDomain, posixError?.code == Int(ENOENT) {
        print("The file doesn't exist")
    }
    else {
        print("Playback failed: \(error)")
    }
}
```

The asset keeps the size the file had when it was opened. If the file is truncated on the server after that, reads of the
part it lost fail with `EIO`, and the part that remains can still be read. AVFoundation reports the error while it loads
the asset; once the tracks are loaded, it may instead treat the missing media as absent, without failing.

## Performance notes

- All requests from AVFoundation share one read-only file handle and read with `SMBFile.pread(upTo:at:)`, in
  blocks of `SMBClient.acceptedReadBlockSize`. Set `SMBConfiguration.blockSize` to tune it.
- Operations on one connection run one after another, so playback shares the connection with anything else you do on
  it. Use a separate connection for playback, such as one from `SMBClient.fork()`, if you run large transfers at
  the same time.

## Sample app

[SampleApp/SMB+AV](https://github.com/RuiNelson/SwiftSMB/tree/main/SampleApp/SMB+AV) is a minimal SwiftUI app that connects to a share and plays an audio or video
file from it, on iOS and macOS. Its `ContentView.swift` is the whole example.
