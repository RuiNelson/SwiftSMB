import AVKit
import SwiftSMB
import SwiftSMBAVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct PlayerScreen: View {
    @State private var player: AVPlayer?

    var body: some View {
        Group {
            if let player {
                VideoPlayer(player: player)
            }
            else {
                ProgressView("Connecting…")
            }
        }
        .task {
            await connectAndPlay()
        }
    }

    private func connectAndPlay() async {
        do {
            let connection = try await SMBClient(
                SMBLocation(host: "RASPBERRYPI.local"),
                share: "Media",
                credentials: SMBCredentials(user: "Anna", password: "1987")
            )

            // The item reads through the connection and keeps it alive for as long as the item exists.
            let item = connection.makePlayerItem(path: "Videos/holiday.mp4")
            player = AVPlayer(playerItem: item)
            player?.play()
        }
        catch {
            print("Could not play the video: \(error)")
        }
    }
}

/// Loads what AVFoundation knows about a video, and a still image from it, without downloading the file.
func poster(for path: String, on connection: SMBClient) async throws -> (duration: CMTime, image: CGImage) {
    let asset = connection.makeAsset(path: path)
    let duration = try await asset.load(.duration)

    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    let (image, _) = try await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600))
    return (duration, image)
}

/// AVFoundation needs to know the format. SwiftSMB infers it from the file extension; say it yourself otherwise.
func extensionlessItem(on connection: SMBClient) -> AVPlayerItem {
    connection.makePlayerItem(path: "Videos/holiday", contentType: .mpeg4Movie)
}
