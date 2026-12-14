import Foundation
import AVFoundation
import MediaPlayer
import UIKit

@MainActor
final class OfflinePlayerManager: ObservableObject {
    @Published var currentVideo: DownloadedVideo?
    @Published var isPlayerSheetPresented = false
    @Published var isPlaying = false
    @Published var loopEnabled = false

    let player = AVPlayer()

    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var rateObserver: NSKeyValueObservation?
    private weak var downloadManager: DownloadManager?

    init() {
        player.allowsExternalPlayback = true
        setupRemoteCommands()
        observePlayerState()
    }

    deinit {
        if let observer = timeObserver {
            player.removeTimeObserver(observer)
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        rateObserver?.invalidate()
    }

    func play(_ video: DownloadedVideo, using manager: DownloadManager, presentSheet: Bool = true) {
        self.downloadManager = manager
        NoAdYouApp.configureAudioSession()

        let mediaURL = manager.fileURL(for: video)
        let item = AVPlayerItem(url: mediaURL)

        currentVideo = video
        player.replaceCurrentItem(with: item)
        player.play()
        isPlaying = true
        if presentSheet {
            isPlayerSheetPresented = true
        }

        updateNowPlayingInfo(for: video, manager: manager)
    }

    func togglePlayPause() {
        if player.timeControlStatus == .playing {
            player.pause()
            isPlaying = false
        } else {
            NoAdYouApp.configureAudioSession()
            player.play()
            isPlaying = true
        }
        refreshNowPlayingElapsedTime()
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        currentVideo = nil
        isPlaying = false
        isPlayerSheetPresented = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func observePlayerState() {
        rateObserver = player.observe(\.timeControlStatus, options: [.new]) { [weak self] avPlayer, _ in
            Task { @MainActor in
                guard let self else { return }
                self.isPlaying = (avPlayer.timeControlStatus == .playing)
                self.refreshNowPlayingElapsedTime()
            }
        }

        let interval = CMTime(seconds: 1, preferredTimescale: CMTimeScale(NSEC_PER_SEC))
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.refreshNowPlayingElapsedTime()
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let item = notification.object as? AVPlayerItem else { return }
            Task { @MainActor in
                guard let self, item == self.player.currentItem else { return }
                if self.loopEnabled {
                    self.player.seek(to: .zero)
                    self.player.play()
                } else {
                    self.playNextIfAvailable()
                }
            }
        }
    }

    private func playNextIfAvailable() {
        guard let current = currentVideo,
              let manager = downloadManager,
              let idx = manager.downloadedVideos.firstIndex(where: { $0.id == current.id }),
              idx + 1 < manager.downloadedVideos.count else {
            isPlaying = false
            return
        }
        let nextVideo = manager.downloadedVideos[idx + 1]
        play(nextVideo, using: manager, presentSheet: false)
    }

    private func setupRemoteCommands() {
        let commandCenter = MPRemoteCommandCenter.shared()

        commandCenter.playCommand.isEnabled = true
        commandCenter.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                NoAdYouApp.configureAudioSession()
                self.player.play()
                self.isPlaying = true
                self.refreshNowPlayingElapsedTime()
            }
            return .success
        }

        commandCenter.pauseCommand.isEnabled = true
        commandCenter.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.player.pause()
                self.isPlaying = false
                self.refreshNowPlayingElapsedTime()
            }
            return .success
        }

        commandCenter.togglePlayPauseCommand.isEnabled = true
        commandCenter.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.togglePlayPause()
            }
            return .success
        }

        commandCenter.skipForwardCommand.isEnabled = true
        commandCenter.skipForwardCommand.preferredIntervals = [15]
        commandCenter.skipForwardCommand.addTarget { [weak self] event in
            guard let skipEvent = event as? MPSkipIntervalCommandEvent else { return .commandFailed }
            Task { @MainActor in
                self?.seek(by: skipEvent.interval)
            }
            return .success
        }

        commandCenter.skipBackwardCommand.isEnabled = true
        commandCenter.skipBackwardCommand.preferredIntervals = [15]
        commandCenter.skipBackwardCommand.addTarget { [weak self] event in
            guard let skipEvent = event as? MPSkipIntervalCommandEvent else { return .commandFailed }
            Task { @MainActor in
                self?.seek(by: -skipEvent.interval)
            }
            return .success
        }

        commandCenter.changePlaybackPositionCommand.isEnabled = true
        commandCenter.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in
                let target = CMTime(seconds: posEvent.positionTime, preferredTimescale: 600)
                await self?.player.seek(to: target)
                self?.refreshNowPlayingElapsedTime()
            }
            return .success
        }
    }

    private func seek(by seconds: TimeInterval) {
        let current = player.currentTime().seconds
        let target = max(0, current + seconds)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
        refreshNowPlayingElapsedTime()
    }

    private func updateNowPlayingInfo(for video: DownloadedVideo, manager: DownloadManager) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: video.title,
            MPMediaItemPropertyArtist: video.author,
            MPMediaItemPropertyPlaybackDuration: TimeInterval(video.durationSeconds),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.currentTime().seconds,
            MPNowPlayingInfoPropertyPlaybackRate: player.rate
        ]

        if let thumbURL = manager.thumbnailURL(for: video),
           let data = try? Data(contentsOf: thumbURL),
           let image = UIImage(data: data) {
            let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            info[MPMediaItemPropertyArtwork] = artwork
        }

        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func refreshNowPlayingElapsedTime() {
        guard var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
        let elapsed = player.currentTime().seconds
        if elapsed.isFinite {
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
        }
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        if let duration = player.currentItem?.duration.seconds, duration.isFinite && duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
