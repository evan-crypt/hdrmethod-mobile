import AVFoundation
import SwiftUI

@main
struct HDRPatcherApp: App {
    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .tint(.amber)
                .preferredColorScheme(.dark)
        }
    }
}

extension Color {
    static let amber = Color(red: 0.95, green: 0.71, blue: 0.27)
}
