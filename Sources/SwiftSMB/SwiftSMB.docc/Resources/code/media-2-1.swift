import AVKit
import SwiftSMB
import SwiftSMBAVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct PlayerScreen: View {
    @State private var player: AVPlayer?

    var body: some View {
        if let player {
            VideoPlayer(player: player)
        }
        else {
            ProgressView("Connecting…")
        }
    }
}
