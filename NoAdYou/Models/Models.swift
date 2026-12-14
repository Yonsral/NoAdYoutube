import Foundation
import Combine

struct StreamOption: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let detail: String
    let videoURL: URL
    let audioURL: URL?
    let isAudioOnly: Bool
    let height: Int
    let estimatedSizeBytes: Int64?

    var formattedSize: String {
        guard let bytes = estimatedSizeBytes, bytes > 0 else { return "Không rõ dung lượng" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

struct VideoStreamInfo: Sendable {
    let videoId: String
    let title: String
    let author: String
    let durationSeconds: Int
    let thumbnailURL: URL?
    let options: [StreamOption]
}

struct DownloadedVideo: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let videoId: String
    let title: String
    let author: String
    let durationSeconds: Int
    let qualityLabel: String
    let isAudioOnly: Bool
    let fileName: String
    let thumbnailFileName: String?
    let fileSizeBytes: Int64
    let createdAt: Date

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }

    var formattedDuration: String {
        Self.formatDuration(durationSeconds)
    }

    static func formatDuration(_ totalSeconds: Int) -> String {
        guard totalSeconds > 0 else { return "0:00" }
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }
}

struct ActiveDownload: Identifiable {
    let id: UUID
    let videoId: String
    let title: String
    let qualityLabel: String
    var progress: Double
    var statusText: String
    var isFailed: Bool = false
    var errorMessage: String?
}

@MainActor
final class AppSettings: ObservableObject {
    private enum Keys {
        static let adBlockEnabled = "settings.adBlockEnabled"
        static let backgroundPlayEnabled = "settings.backgroundPlayEnabled"
        static let autoSkipAds = "settings.autoSkipAds"
    }

    @Published var adBlockEnabled: Bool {
        didSet { UserDefaults.standard.set(adBlockEnabled, forKey: Keys.adBlockEnabled) }
    }

    @Published var backgroundPlayEnabled: Bool {
        didSet { UserDefaults.standard.set(backgroundPlayEnabled, forKey: Keys.backgroundPlayEnabled) }
    }

    @Published var autoSkipAds: Bool {
        didSet { UserDefaults.standard.set(autoSkipAds, forKey: Keys.autoSkipAds) }
    }

    init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Keys.adBlockEnabled) == nil {
            defaults.set(true, forKey: Keys.adBlockEnabled)
        }
        if defaults.object(forKey: Keys.backgroundPlayEnabled) == nil {
            defaults.set(true, forKey: Keys.backgroundPlayEnabled)
        }
        if defaults.object(forKey: Keys.autoSkipAds) == nil {
            defaults.set(true, forKey: Keys.autoSkipAds)
        }

        self.adBlockEnabled = defaults.bool(forKey: Keys.adBlockEnabled)
        self.backgroundPlayEnabled = defaults.bool(forKey: Keys.backgroundPlayEnabled)
        self.autoSkipAds = defaults.bool(forKey: Keys.autoSkipAds)
    }
}
