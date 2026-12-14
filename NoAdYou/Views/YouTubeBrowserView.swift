import SwiftUI

struct YouTubeBrowserView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var downloadManager: DownloadManager
    @StateObject private var webViewModel = YouTubeWebViewModel()

    @State private var isExtracting = false
    @State private var extractedInfo: VideoStreamInfo?
    @State private var extractError: String?
    @State private var showErrorAlert = false
    @State private var showManualLinkPrompt = false
    @State private var manualLinkInput = ""
    @State private var toastMessage: String?

    private let extractor = YouTubeExtractor()

    var body: some View {
        VStack(spacing: 0) {
            browserToolbar

            ZStack(alignment: .bottom) {
                YouTubeWebView(viewModel: webViewModel, settings: settings)
                    .ignoresSafeArea(edges: .horizontal)

                if let toastMessage {
                    Text(toastMessage)
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial)
                        .clipShape(Capsule())
                        .shadow(radius: 6)
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .onChange(of: settings.adBlockEnabled) { _ in
            webViewModel.applyScripts(from: settings)
            webViewModel.reload()
        }
        .onChange(of: settings.backgroundPlayEnabled) { _ in
            webViewModel.applyScripts(from: settings)
            webViewModel.reload()
        }
        .onChange(of: settings.autoSkipAds) { _ in
            webViewModel.applyScripts(from: settings)
            webViewModel.reload()
        }
        .sheet(item: Binding(
            get: { extractedInfo.map { IdentifiableVideoInfo(info: $0) } },
            set: { if $0 == nil { extractedInfo = nil } }
        )) { wrapper in
            QualityPickerSheet(info: wrapper.info) { option in
                downloadManager.startDownload(info: wrapper.info, option: option)
                extractedInfo = nil
                showToast("Đang tải: \(option.label)")
            }
        }
        .alert("Không thể lấy link tải", isPresented: $showErrorAlert) {
            Button("Đóng", role: .cancel) {}
        } message: {
            Text(extractError ?? "Đã xảy ra lỗi không xác định.")
        }
        .alert("Tải từ link YouTube", isPresented: $showManualLinkPrompt) {
            TextField("Dán link youtube.com hoặc youtu.be...", text: $manualLinkInput)
            Button("Hủy", role: .cancel) { manualLinkInput = "" }
            Button("Lấy link") {
                let raw = manualLinkInput
                manualLinkInput = ""
                if let vid = Self.parseVideoId(from: raw) {
                    Task { await fetchStreams(for: vid) }
                } else {
                    extractError = "Link không chứa mã video YouTube hợp lệ."
                    showErrorAlert = true
                }
            }
        }
    }

    private var browserToolbar: some View {
        HStack(spacing: 10) {
            Button { webViewModel.goBack() } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(!webViewModel.canGoBack)

            Button { webViewModel.goForward() } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(!webViewModel.canGoForward)

            Button { webViewModel.goHome() } label: {
                Image(systemName: "house")
            }

            Button { webViewModel.reload() } label: {
                Image(systemName: webViewModel.isLoading ? "xmark" : "arrow.clockwise")
            }

            Spacer()

            HStack(spacing: 4) {
                Image(systemName: settings.adBlockEnabled ? "shield.checkered" : "shield.slash")
                    .foregroundStyle(settings.adBlockEnabled ? Color.green : Color.secondary)
                Text("\(webViewModel.blockedAdsCount)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color(.secondarySystemBackground))
            .clipShape(Capsule())

            Button {
                showManualLinkPrompt = true
            } label: {
                Image(systemName: "link.badge.plus")
            }

            Button {
                if let videoId = webViewModel.currentVideoId {
                    Task { await fetchStreams(for: videoId) }
                }
            } label: {
                if isExtracting {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label("Tải", systemImage: "arrow.down.circle.fill")
                        .font(.subheadline.weight(.semibold))
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.small)
            .disabled(webViewModel.currentVideoId == nil || isExtracting)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(.systemBackground))
        .overlay(Divider(), alignment: .bottom)
    }

    private func fetchStreams(for videoId: String) async {
        isExtracting = true
        defer { isExtracting = false }

        do {
            let info = try await extractor.extract(videoId: videoId)
            extractedInfo = info
        } catch {
            extractError = error.localizedDescription
            showErrorAlert = true
        }
    }

    private func showToast(_ text: String) {
        withAnimation {
            toastMessage = text
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            withAnimation {
                if toastMessage == text {
                    toastMessage = nil
                }
            }
        }
    }

    static func parseVideoId(from input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count == 11, trimmed.range(of: "^[a-zA-Z0-9_-]{11}$", options: .regularExpression) != nil {
            return trimmed
        }
        guard let url = URL(string: trimmed) else { return nil }
        if url.host?.contains("youtu.be") == true {
            let pathId = url.pathComponents.dropFirst().first
            if let pathId, pathId.count == 11 { return pathId }
        }
        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let v = components.queryItems?.first(where: { $0.name == "v" })?.value,
           v.count == 11 {
            return v
        }
        let parts = url.pathComponents
        for idx in 0..<parts.count {
            if (parts[idx] == "shorts" || parts[idx] == "live"), idx + 1 < parts.count {
                let candidate = parts[idx + 1]
                if candidate.count == 11 { return candidate }
            }
        }
        return nil
    }
}

private struct IdentifiableVideoInfo: Identifiable {
    var id: String { info.videoId }
    let info: VideoStreamInfo
}

private struct QualityPickerSheet: View {
    let info: VideoStreamInfo
    let onSelect: (StreamOption) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        if let thumbURL = info.thumbnailURL {
                            AsyncImage(url: thumbURL) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                Color.gray.opacity(0.3)
                            }
                            .frame(width: 96, height: 54)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text(info.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(2)
                            Text("\(info.author) • \(DownloadedVideo.formatDuration(info.durationSeconds))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("Chọn chất lượng tải về") {
                    ForEach(info.options) { option in
                        Button {
                            onSelect(option)
                        } label: {
                            HStack {
                                Image(systemName: option.isAudioOnly ? "music.note" : "film")
                                    .foregroundStyle(.red)
                                    .frame(width: 24)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(option.label)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text("\(option.detail) • \(option.formattedSize)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()
                                Image(systemName: "arrow.down.circle")
                                    .foregroundStyle(.red)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Tải video offline")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Đóng") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
