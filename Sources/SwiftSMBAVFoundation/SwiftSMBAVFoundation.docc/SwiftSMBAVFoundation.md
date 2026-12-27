# ``SwiftSMBAVFoundation``

Play audio and video straight from an SMB share with AVFoundation.

@Metadata {
    @PageImage(purpose: card, source: "card", alt: "A video player streaming from a share.")
    @PageColor(blue)
}

## Overview

`SwiftSMBAVFoundation` adds two methods to `SMBClient`: one that returns an `AVPlayerItem` and one that
returns the underlying `AVURLAsset`. Both are backed by positional reads on the share, so playback starts as soon as
AVFoundation has the bytes it needs and seeking only fetches the ranges around the new position.

```swift
import AVFoundation
import SwiftSMB
import SwiftSMBAVFoundation

let player = AVPlayer(playerItem: connection.makePlayerItem(path: "Videos/holiday.mp4"))
player.play()
```

The module is empty on watchOS, Linux, and Android, where AVFoundation's resource loader isn't available.

This module builds on [SwiftSMB](https://ruinelson.github.io/SwiftSMB/documentation/swiftsmb). The [SwiftSMB tutorials](https://ruinelson.github.io/SwiftSMB/tutorials/swiftsmb-tutorials) include a step-by-step chapter on playing media.

## Topics

### Essentials

- <doc:PlayingMedia>

### Creating players and assets

- ``SwiftSMB/SMBClientProtocol/makePlayerItem(path:contentType:)``
- ``SwiftSMB/SMBClientProtocol/makeAsset(path:contentType:options:)``
