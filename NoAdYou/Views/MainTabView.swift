import SwiftUI

struct MainTabView: View {
    @EnvironmentObject private var downloadManager: DownloadManager

    var body: some View {
        TabView {
            YouTubeBrowserView()
                .tabItem {
                    Label("YouTube", systemImage: "play.tv")
                }

            OfflineLibraryView()
                .tabItem {
                    Label("Offline", systemImage: "arrow.down.circle")
                }
                .badge(downloadManager.activeDownloads.count)

            SettingsView()
                .tabItem {
                    Label("Cài đặt", systemImage: "gearshape")
                }
        }
        .tint(.red)
    }
}
