import SwiftSMB
import SwiftSMBEXIFKit
import SwiftUI

#if canImport(UIKit)
    import UIKit

    typealias PlatformImage = UIImage
    extension Image {
        init(platformImage: PlatformImage) { self.init(uiImage: platformImage) }
    }
#else
    import AppKit

    typealias PlatformImage = NSImage
    extension Image {
        init(platformImage: PlatformImage) { self.init(nsImage: platformImage) }
    }
#endif

/// Shows the thumbnail stored in a photo on the share, without downloading the photo.
struct ThumbnailView: View {
    let connection: SMB.Connection
    let path: String

    @State private var thumbnail: PlatformImage?

    var body: some View {
        Group {
            if let thumbnail {
                Image(platformImage: thumbnail)
                    .resizable()
                    .scaledToFill()
            }
            else {
                Color.gray.opacity(0.2)
            }
        }
        .frame(width: 120, height: 120)
        .clipped()
        .task {
            // `imageMetadata(at:)` reads the thumbnail along with the metadata, and keeps it in the structure.
            guard let metadata = try? await connection.imageMetadata(at: path),
                  let data = try? await metadata.readThumbnail() else {
                return
            }
            thumbnail = PlatformImage(data: data)
        }
    }
}
