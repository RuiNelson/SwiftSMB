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
