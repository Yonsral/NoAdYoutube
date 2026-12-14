import SwiftUI
import AVFoundation
import UIKit

@main
struct NoAdYouApp: App {
    @StateObject private var settings = AppSettings()
    @StateObject private var downloadManager = DownloadManager()
    @StateObject private var offlinePlayer = OfflinePlayerManager()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        Self.configureAudioSession()
        UIApplication.shared.beginReceivingRemoteControlEvents()
    }

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environmentObject(settings)
                .environmentObject(downloadManager)
                .environmentObject(offlinePlayer)
                .preferredColorScheme(.dark)
                .onChange(of: scenePhase) { newPhase in
                    if newPhase == .active || newPhase == .background {
                        Self.configureAudioSession()
                    }
                }
        }
    }

    static func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playback,
                mode: .moviePlayback,
                options: [.allowAirPlay, .allowBluetoothA2DP]
            )
            try session.setActive(true)
        } catch {
            print("AVAudioSession setup error: \(error.localizedDescription)")
        }
    }
}
