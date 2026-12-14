import Foundation
import Photos
import UIKit

@MainActor
final class DownloadManager: ObservableObject {
    @Published var activeDownloads: [ActiveDownload] = []
    @Published var downloadedVideos: [DownloadedVideo] = []

    private let fileManager = FileManager.default
    private var runningTasks: [UUID: Task<Void, Never>] = [:]

    private var baseDirectory: URL {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("NoAdYou", isDirectory: true)
    }

    private var videosDirectory: URL {
        baseDirectory.appendingPathComponent("Videos", isDirectory: true)
    }

    private var thumbnailsDirectory: URL {
        baseDirectory.appendingPathComponent("Thumbnails", isDirectory: true)
    }

    private var metadataURL: URL {
        baseDirectory.appendingPathComponent("downloads.json")
    }

    init() {
        createDirectoriesIfNeeded()
        loadMetadata()
    }

    var totalStorageBytes: Int64 {
        downloadedVideos.reduce(0) { $0 + $1.fileSizeBytes }
    }

    func fileURL(for video: DownloadedVideo) -> URL {
        videosDirectory.appendingPathComponent(video.fileName)
    }

    func thumbnailURL(for video: DownloadedVideo) -> URL? {
        guard let thumbName = video.thumbnailFileName else { return nil }
        let url = thumbnailsDirectory.appendingPathComponent(thumbName)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    func startDownload(info: VideoStreamInfo, option: StreamOption) {
        let downloadId = UUID()
        let entry = ActiveDownload(
            id: downloadId,
            videoId: info.videoId,
            title: info.title,
            qualityLabel: option.label,
            progress: 0.0,
            statusText: "Đang chuẩn bị tải..."
        )
        activeDownloads.insert(entry, at: 0)

        let task = Task {
            await performDownload(downloadId: downloadId, info: info, option: option)
        }
        runningTasks[downloadId] = task
    }

    func cancelDownload(id: UUID) {
        runningTasks[id]?.cancel()
        runningTasks[id] = nil
        activeDownloads.removeAll { $0.id == id }
    }

    func dismissFailedDownload(id: UUID) {
        activeDownloads.removeAll { $0.id == id }
    }

    func deleteVideo(_ video: DownloadedVideo) {
        let mediaPath = fileURL(for: video)
        try? fileManager.removeItem(at: mediaPath)
        if let thumbURL = thumbnailURL(for: video) {
            try? fileManager.removeItem(at: thumbURL)
        }
        downloadedVideos.removeAll { $0.id == video.id }
        saveMetadata()
    }

    func deleteAllVideos() {
        for video in downloadedVideos {
            try? fileManager.removeItem(at: fileURL(for: video))
            if let thumbURL = thumbnailURL(for: video) {
                try? fileManager.removeItem(at: thumbURL)
            }
        }
        downloadedVideos.removeAll()
        saveMetadata()
    }

    func saveToPhotos(_ video: DownloadedVideo) async throws {
        let sourceURL = fileURL(for: video)
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw NSError(
                domain: "NoAdYou",
                code: 403,
                userInfo: [NSLocalizedDescriptionKey: "Chưa cấp quyền lưu vào Thư viện Ảnh trong Cài đặt iPhone."]
            )
        }

        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: sourceURL)
        }
    }

    private func performDownload(downloadId: UUID, info: VideoStreamInfo, option: StreamOption) async {
        let bgTaskId = UIApplication.shared.beginBackgroundTask(withName: "NoAdYouDownload") {
            // Expiration handler
        }
        defer {
            UIApplication.shared.endBackgroundTask(bgTaskId)
            runningTasks[downloadId] = nil
        }

        do {
            createDirectoriesIfNeeded()
            let ext = option.isAudioOnly ? "m4a" : "mp4"
            let finalFileName = "\(downloadId.uuidString).\(ext)"
            let finalURL = videosDirectory.appendingPathComponent(finalFileName)

            if let audioURL = option.audioURL {
                // Download video track (0 -> 65%)
                updateDownload(id: downloadId, progress: 0.02, status: "Đang tải luồng video...")
                let tempVideo = fileManager.temporaryDirectory.appendingPathComponent("\(downloadId.uuidString)_v.mp4")
                try await SingleFileDownloader.download(from: option.videoURL, to: tempVideo) { [weak self] frac in
                    Task { @MainActor in
                        self?.updateDownload(id: downloadId, progress: frac * 0.65, status: "Đang tải video (\(Int(frac * 100))%)")
                    }
                }

                try Task.checkCancellation()

                // Download audio track (65% -> 90%)
                updateDownload(id: downloadId, progress: 0.66, status: "Đang tải luồng âm thanh...")
                let tempAudio = fileManager.temporaryDirectory.appendingPathComponent("\(downloadId.uuidString)_a.m4a")
                try await SingleFileDownloader.download(from: audioURL, to: tempAudio) { [weak self] frac in
                    Task { @MainActor in
                        self?.updateDownload(id: downloadId, progress: 0.65 + frac * 0.25, status: "Đang tải âm thanh (\(Int(frac * 100))%)")
                    }
                }

                try Task.checkCancellation()

                // Mux on device
                updateDownload(id: downloadId, progress: 0.92, status: "Đang ghép video & âm thanh...")
                try await MediaMuxer.mux(videoURL: tempVideo, audioURL: tempAudio, outputURL: finalURL)

                try? fileManager.removeItem(at: tempVideo)
                try? fileManager.removeItem(at: tempAudio)
            } else {
                updateDownload(id: downloadId, progress: 0.02, status: "Đang tải về máy...")
                try await SingleFileDownloader.download(from: option.videoURL, to: finalURL) { [weak self] frac in
                    Task { @MainActor in
                        self?.updateDownload(id: downloadId, progress: frac * 0.95, status: "Đang tải (\(Int(frac * 100))%)")
                    }
                }
            }

            try Task.checkCancellation()

            // Download thumbnail if available
            var thumbFileName: String?
            if let thumbURL = info.thumbnailURL {
                let candidateName = "\(downloadId.uuidString).jpg"
                let destThumb = thumbnailsDirectory.appendingPathComponent(candidateName)
                if let (data, _) = try? await URLSession.shared.data(from: thumbURL) {
                    try? data.write(to: destThumb)
                    thumbFileName = candidateName
                }
            }

            let attrs = try fileManager.attributesOfItem(atPath: finalURL.path)
            let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0

            let item = DownloadedVideo(
                id: downloadId,
                videoId: info.videoId,
                title: info.title,
                author: info.author,
                durationSeconds: info.durationSeconds,
                qualityLabel: option.label,
                isAudioOnly: option.isAudioOnly,
                fileName: finalFileName,
                thumbnailFileName: thumbFileName,
                fileSizeBytes: fileSize,
                createdAt: Date()
            )

            downloadedVideos.insert(item, at: 0)
            saveMetadata()
            activeDownloads.removeAll { $0.id == downloadId }
        } catch is CancellationError {
            activeDownloads.removeAll { $0.id == downloadId }
        } catch {
            if let idx = activeDownloads.firstIndex(where: { $0.id == downloadId }) {
                activeDownloads[idx].isFailed = true
                activeDownloads[idx].statusText = "Tải thất bại"
                activeDownloads[idx].errorMessage = error.localizedDescription
            }
        }
    }

    private func updateDownload(id: UUID, progress: Double, status: String) {
        guard let idx = activeDownloads.firstIndex(where: { $0.id == id }) else { return }
        activeDownloads[idx].progress = min(max(progress, 0), 1)
        activeDownloads[idx].statusText = status
    }

    private func createDirectoriesIfNeeded() {
        try? fileManager.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: videosDirectory, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: thumbnailsDirectory, withIntermediateDirectories: true)
    }

    private func loadMetadata() {
        guard let data = try? Data(contentsOf: metadataURL),
              let decoded = try? JSONDecoder().decode([DownloadedVideo].self, from: data) else {
            return
        }
        downloadedVideos = decoded.filter {
            fileManager.fileExists(atPath: videosDirectory.appendingPathComponent($0.fileName).path)
        }
    }

    private func saveMetadata() {
        if let data = try? JSONEncoder().encode(downloadedVideos) {
            try? data.write(to: metadataURL, options: .atomic)
        }
    }
}

private final class SingleFileDownloader: NSObject, URLSessionDownloadDelegate {
    private let destinationURL: URL
    private let onProgress: (Double) -> Void
    private var continuation: CheckedContinuation<Void, Error>?
    private var session: URLSession?
    private var moveError: Error?

    private init(destinationURL: URL, onProgress: @escaping (Double) -> Void) {
        self.destinationURL = destinationURL
        self.onProgress = onProgress
    }

    static func download(from url: URL, to destination: URL, onProgress: @escaping (Double) -> Void) async throws {
        let helper = SingleFileDownloader(destinationURL: destination, onProgress: onProgress)
        try await helper.start(url: url)
    }

    private func start(url: URL) async throws {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 3600

        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        self.session = session

        var request = URLRequest(url: url)
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://www.youtube.com/", forHTTPHeaderField: "Referer")

        let task = session.downloadTask(with: request)

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                self.continuation = cont
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let progress = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        onProgress(progress)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            try FileManager.default.moveItem(at: location, to: destinationURL)
        } catch {
            moveError = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        defer {
            session.finishTasksAndInvalidate()
            self.session = nil
        }
        guard let cont = continuation else { return }
        continuation = nil

        if let error {
            cont.resume(throwing: error)
        } else if let moveError {
            cont.resume(throwing: moveError)
        } else {
            cont.resume()
        }
    }
}
