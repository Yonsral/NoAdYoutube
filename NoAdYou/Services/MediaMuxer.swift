import Foundation
import AVFoundation

enum MediaMuxError: LocalizedError {
    case missingTracks
    case exportSessionCreationFailed
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingTracks:
            return "Không đọc được track video hoặc audio để ghép."
        case .exportSessionCreationFailed:
            return "Không thể khởi tạo trình ghép video trên iOS."
        case .exportFailed(let reason):
            return "Ghép video thất bại: \(reason)"
        }
    }
}

enum MediaMuxer {
    nonisolated static func mux(videoURL: URL, audioURL: URL, outputURL: URL) async throws {
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }

        let videoAsset = AVURLAsset(url: videoURL)
        let audioAsset = AVURLAsset(url: audioURL)

        let videoTracks = try await videoAsset.loadTracks(withMediaType: .video)
        let audioTracks = try await audioAsset.loadTracks(withMediaType: .audio)

        guard let sourceVideoTrack = videoTracks.first,
              let sourceAudioTrack = audioTracks.first else {
            throw MediaMuxError.missingTracks
        }

        let videoDuration = try await videoAsset.load(.duration)
        let audioDuration = try await audioAsset.load(.duration)
        let targetDuration = CMTimeMinimum(videoDuration, audioDuration)

        let composition = AVMutableComposition()

        guard let compVideoTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ),
        let compAudioTrack = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw MediaMuxError.exportSessionCreationFailed
        }

        let videoRange = CMTimeRange(start: .zero, duration: targetDuration)
        try compVideoTrack.insertTimeRange(videoRange, of: sourceVideoTrack, at: .zero)
        try compAudioTrack.insertTimeRange(videoRange, of: sourceAudioTrack, at: .zero)

        let preferredTransform = try await sourceVideoTrack.load(.preferredTransform)
        compVideoTrack.preferredTransform = preferredTransform

        guard let exporter = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetPassthrough
        ) else {
            throw MediaMuxError.exportSessionCreationFailed
        }

        exporter.outputURL = outputURL
        exporter.outputFileType = .mp4
        exporter.shouldOptimizeForNetworkUse = true

        try await exportWithSession(exporter)
    }

    private nonisolated static func exportWithSession(_ exporter: AVAssetExportSession) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            exporter.exportAsynchronously {
                switch exporter.status {
                case .completed:
                    continuation.resume()
                case .failed:
                    let msg = exporter.error?.localizedDescription ?? "Lỗi không xác định"
                    continuation.resume(throwing: MediaMuxError.exportFailed(msg))
                case .cancelled:
                    continuation.resume(throwing: MediaMuxError.exportFailed("Đã hủy"))
                default:
                    continuation.resume(throwing: MediaMuxError.exportFailed("Trạng thái \(exporter.status.rawValue)"))
                }
            }
        }
    }
}
