# ``SwiftSMBEXIFKit``

Read, edit, and strip the EXIF metadata of images on an SMB share with EXIFKit.

@Metadata {
    @PageImage(purpose: card, source: "card", alt: "A photo with its embedded thumbnail and metadata tags.")
    @PageColor(blue)
}

## Overview

`SwiftSMBEXIFKit` connects [EXIFKit](https://github.com/RuiNelson/EXIFKit) to SwiftSMB. Reading fetches only the byte
ranges that hold metadata, typically a few kilobytes, so browsing a share of photos doesn't mean downloading it.
Edits are written to a temporary file next to the destination and renamed into place, so a failure leaves the image
as it was.

```swift
import SwiftSMB
import SwiftSMBEXIFKit

let metadata = try await connection.imageMetadata(path: "2026/IMG_0001.HEIC")
print(metadata.make, metadata.model, metadata.dateTimeOriginal)
let thumbnail = try await metadata.readThumbnail()
```

The module re-exports EXIFKit, so `import SwiftSMBEXIFKit` also brings in EXIFKit's types. It is only populated when
SwiftSMB's `EXIFKit` package trait is enabled.

This module builds on [SwiftSMB](https://ruinelson.github.io/SwiftSMB/documentation/swiftsmb). The [SwiftSMB tutorials](https://ruinelson.github.io/SwiftSMB/tutorials/swiftsmb-tutorials) include a step-by-step chapter on reading metadata and thumbnails.

## Topics

### Essentials

- <doc:ReadingAndEditingImageMetadata>

### Working with images by path

- ``SwiftSMB/SMBClientProtocol/imageMetadata(path:format:options:)``
- ``SwiftSMB/SMBClientProtocol/writeImageMetadata(_:path:to:format:options:)``
- ``SwiftSMB/SMBClientProtocol/removeImageMetadata(path:to:format:options:)``

### Working with file handles

- ``SwiftSMB/SMBFileProtocol/imageMetadata(format:options:)``
- ``SwiftSMB/SMBFileProtocol/writeImageMetadata(_:to:format:options:)``
- ``SwiftSMB/SMBFileProtocol/removeImageMetadata(to:format:options:)``

### Errors

- ``SMBFileHandleForEXIFKitError``
