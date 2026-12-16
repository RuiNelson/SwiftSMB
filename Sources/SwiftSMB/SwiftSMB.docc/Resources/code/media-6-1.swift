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
            let connection = try await SMB.connect(
                server: SMB.Server(host: "RASPBERRYPI.local"),
                credentials: SMB.Credentials(user: "Anna", password: "1987"),
                share: "Media"
            )

            // The item reads through the connection and keeps it alive for as long as the item exists.
            let item = connection.makePlayerItem(at: "Videos/holiday.mp4")
            player = AVPlayer(playerItem: item)
            player?.play()
        }
        catch {
            print("Could not play the video: \(error)")
        }
    }
}

/// Loads what AVFoundation knows about a video, and a still image from it, without downloading the file.
func poster(for path: String, on connection: SMB.Connection) async throws -> (duration: CMTime, image: CGImage) {
    let asset = connection.makeAsset(at: path)
    let duration = try await asset.load(.duration)

    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    let (image, _) = try await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600))
    return (duration, image)
}

/// AVFoundation needs to know the format. SwiftSMB infers it from the file extension; say it yourself otherwise.
func extensionlessItem(on connection: SMB.Connection) -> AVPlayerItem {
    connection.makePlayerItem(at: "Videos/holiday", contentType: .mpeg4Movie)
}

/// Problems such as a missing file show up the way AVFoundation reports any loading failure. Keep the returned
/// observation alive for as long as you need it.
func observeFailure(of item: AVPlayerItem) -> NSKeyValueObservation {
    item.observe(\.status) { item, _ in
        guard item.status == .failed, let error = item.error as NSError? else {
            return
        }

        // AVFoundation keeps only the POSIX code of the SMB error.
        let posixError = error.userInfo[NSUnderlyingErrorKey] as? NSError
        if posixError?.domain == NSPOSIXErrorDomain, posixError?.code == Int(ENOENT) {
            print("The file doesn't exist")
        }
        else {
            print("Playback failed: \(error)")
        }
    }
}

/// Operations on a connection run one after another. Play on a connection of its own, so that a large transfer started
/// elsewhere doesn't make the video stutter.
func playbackItem(from connection: SMB.Connection, path: String) async throws -> AVPlayerItem {
    let playback = try await connection.fork()
    return playback.makePlayerItem(at: path)
}
