import SwiftUI
import UIKit

struct OfflineLibraryView: View {
    @EnvironmentObject private var downloadManager: DownloadManager
    @EnvironmentObject private var offlinePlayer: OfflinePlayerManager

    @State private var shareURL: URL?
    @State private var alertMessage: String?
    @State private var showAlert = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                List {
                    if !downloadManager.activeDownloads.isEmpty {
                        Section("Đang tải") {
                            ForEach(downloadManager.activeDownloads) { item in
                                ActiveDownloadRow(item: item) {
                                    if item.isFailed {
                                        downloadManager.dismissFailedDownload(id: item.id)
                                    } else {
                                        downloadManager.cancelDownload(id: item.id)
                                    }
                                }
                            }
                        }
                    }

                    Section {
                        if downloadManager.downloadedVideos.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "arrow.down.doc")
                                    .font(.system(size: 36))
                                    .foregroundStyle(.secondary)
                                Text("Chưa có video offline")
                                    .font(.headline)
                                Text("Mở video bên tab YouTube và bấm nút Tải ở góc phải để lưu về máy.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                            .listRowBackground(Color.clear)
                        } else {
                            ForEach(downloadManager.downloadedVideos) { video in
                                DownloadedVideoRow(
                                    video: video,
                                    thumbnailURL: downloadManager.thumbnailURL(for: video),
                                    isCurrentlyPlaying: offlinePlayer.currentVideo?.id == video.id
                                )
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    offlinePlayer.play(video, using: downloadManager)
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        if offlinePlayer.currentVideo?.id == video.id {
                                            offlinePlayer.stop()
                                        }
                                        downloadManager.deleteVideo(video)
                                    } label: {
                                        Label("Xóa", systemImage: "trash")
                                    }
                                }
                                .contextMenu {
                                    Button {
                                        offlinePlayer.play(video, using: downloadManager)
                                    } label: {
                                        Label("Phát ngay", systemImage: "play.fill")
                                    }

                                    if !video.isAudioOnly {
                                        Button {
                                            Task { await saveToPhotos(video) }
                                        } label: {
                                            Label("Lưu vào Ảnh (Photos)", systemImage: "photo.on.rectangle")
                                        }
                                    }

                                    Button {
                                        shareURL = downloadManager.fileURL(for: video)
                                    } label: {
                                        Label("Chia sẻ / Lưu vào Tệp", systemImage: "square.and.arrow.up")
                                    }

                                    Button(role: .destructive) {
                                        if offlinePlayer.currentVideo?.id == video.id {
                                            offlinePlayer.stop()
                                        }
                                        downloadManager.deleteVideo(video)
                                    } label: {
                                        Label("Xóa file", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    } header: {
                        HStack {
                            Text("Đã lưu (\(downloadManager.downloadedVideos.count))")
                            Spacer()
                            if downloadManager.totalStorageBytes > 0 {
                                Text(ByteCountFormatter.string(fromByteCount: downloadManager.totalStorageBytes, countStyle: .file))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if let current = offlinePlayer.currentVideo {
                    miniPlayerBar(for: current)
                }
            }
            .navigationTitle("Thư viện Offline")
            .sheet(isPresented: $offlinePlayer.isPlayerSheetPresented) {
                OfflinePlayerSheet()
            }
            .sheet(item: Binding(
                get: { shareURL.map { ShareItem(url: $0) } },
                set: { if $0 == nil { shareURL = nil } }
            )) { item in
                ShareSheet(items: [item.url])
            }
            .alert("Thông báo", isPresented: $showAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(alertMessage ?? "")
            }
        }
    }

    private func miniPlayerBar(for video: DownloadedVideo) -> some View {
        HStack(spacing: 12) {
            Image(systemName: video.isAudioOnly ? "music.note" : "film")
                .foregroundStyle(.red)
                .frame(width: 32, height: 32)
                .background(Color.red.opacity(0.15))
                .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text(video.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text(offlinePlayer.isPlaying ? "Đang phát offline" : "Đang tạm dừng")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                offlinePlayer.togglePlayPause()
            } label: {
                Image(systemName: offlinePlayer.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
            }

            Button {
                offlinePlayer.stop()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemBackground))
        .overlay(Divider(), alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture {
            offlinePlayer.isPlayerSheetPresented = true
        }
    }

    private func saveToPhotos(_ video: DownloadedVideo) async {
        do {
            try await downloadManager.saveToPhotos(video)
            alertMessage = "Đã lưu video vào Thư viện Ảnh trên iPhone."
        } catch {
            alertMessage = error.localizedDescription
        }
        showAlert = true
    }
}

private struct ActiveDownloadRow: View {
    let item: ActiveDownload
    let onAction: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(item.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Spacer()
                Button(action: onAction) {
                    Image(systemName: item.isFailed ? "xmark.circle" : "stop.circle.fill")
                        .foregroundStyle(item.isFailed ? Color.secondary : Color.red)
                }
                .buttonStyle(.plain)
            }

            if item.isFailed {
                Text(item.errorMessage ?? item.statusText)
                    .font(.caption)
                    .foregroundStyle(.red)
            } else {
                ProgressView(value: item.progress)
                    .tint(.red)
                HStack {
                    Text(item.statusText)
                    Spacer()
                    Text(item.qualityLabel)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct DownloadedVideoRow: View {
    let video: DownloadedVideo
    let thumbnailURL: URL?
    let isCurrentlyPlaying: Bool

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                if let thumbnailURL,
                   let data = try? Data(contentsOf: thumbnailURL),
                   let uiImage = UIImage(data: data) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color(.tertiarySystemFill)
                    Image(systemName: video.isAudioOnly ? "music.note" : "play.rectangle.fill")
                        .foregroundStyle(.red)
                }
            }
            .frame(width: 96, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 4) {
                Text(video.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isCurrentlyPlaying ? .red : .primary)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    Text(video.qualityLabel)
                    Text("•")
                    Text(video.formattedDuration)
                    Text("•")
                    Text(video.formattedSize)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()

            if isCurrentlyPlaying {
                Image(systemName: "speaker.wave.2.fill")
                    .foregroundStyle(.red)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
