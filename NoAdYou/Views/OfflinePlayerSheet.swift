import SwiftUI
import AVKit

struct NativeAVPlayerView: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.updatesNowPlayingInfoCenter = false
        return controller
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        if uiViewController.player !== player {
            uiViewController.player = player
        }
    }
}

struct OfflinePlayerSheet: View {
    @EnvironmentObject private var offlinePlayer: OfflinePlayerManager
    @EnvironmentObject private var downloadManager: DownloadManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let video = offlinePlayer.currentVideo {
                    NativeAVPlayerView(player: offlinePlayer.player)
                        .frame(maxWidth: .infinity)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .background(Color.black)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .padding(.horizontal)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(video.title)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(3)

                        HStack(spacing: 8) {
                            Text(video.author)
                            Text("•")
                            Text(video.qualityLabel)
                            Text("•")
                            Text(video.formattedSize)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)

                    HStack(spacing: 16) {
                        Button {
                            offlinePlayer.loopEnabled.toggle()
                        } label: {
                            Label(
                                offlinePlayer.loopEnabled ? "Đang lặp lại" : "Lặp lại",
                                systemImage: offlinePlayer.loopEnabled ? "repeat.1" : "repeat"
                            )
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(offlinePlayer.loopEnabled ? Color.red.opacity(0.2) : Color(.secondarySystemBackground))
                            .foregroundStyle(offlinePlayer.loopEnabled ? .red : .primary)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }

                        Button {
                            offlinePlayer.togglePlayPause()
                        } label: {
                            Label(
                                offlinePlayer.isPlaying ? "Tạm dừng" : "Phát tiếp",
                                systemImage: offlinePlayer.isPlaying ? "pause.fill" : "play.fill"
                            )
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.red)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    .padding(.horizontal)

                    Text("Mẹo: Bạn có thể khóa màn hình hoặc vuốt thoát ra ngoài để nghe tiếp ở chế độ nền / Picture-in-Picture.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)

                    Spacer()
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "play.slash")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("Không có video đang phát")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(.top)
            .navigationTitle("Trình phát Offline")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Thu nhỏ") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Dừng hẳn", role: .destructive) {
                        offlinePlayer.stop()
                        dismiss()
                    }
                }
            }
        }
    }
}
