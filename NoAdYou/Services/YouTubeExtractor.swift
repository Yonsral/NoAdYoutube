import Foundation

enum ExtractorError: LocalizedError {
    case invalidVideoId
    case networkFailure(String)
    case noPlayableStreams(String)

    var errorDescription: String? {
        switch self {
        case .invalidVideoId:
            return "Không tìm thấy mã video YouTube hợp lệ."
        case .networkFailure(let reason):
            return "Lỗi kết nối YouTube: \(reason)"
        case .noPlayableStreams(let reason):
            return reason
        }
    }
}

struct YouTubeExtractor: Sendable {
    private struct ClientProfile: Sendable {
        let name: String
        let clientName: String
        let clientVersion: String
        let userAgent: String
        let stringContext: [String: String]
        let androidSdkVersion: Int?
    }

    private let profiles: [ClientProfile] = [
        ClientProfile(
            name: "IOS",
            clientName: "IOS",
            clientVersion: "19.29.1",
            userAgent: "com.google.ios.youtube/19.29.1 (iPhone16,2; U; CPU iOS 17_5_1 like Mac OS X;)",
            stringContext: [
                "deviceMake": "Apple",
                "deviceModel": "iPhone16,2",
                "osName": "iPhone",
                "osVersion": "17.5.1.21F90",
                "hl": "vi",
                "gl": "VN"
            ],
            androidSdkVersion: nil
        ),
        ClientProfile(
            name: "ANDROID",
            clientName: "ANDROID",
            clientVersion: "19.29.37",
            userAgent: "com.google.android.youtube/19.29.37 (Linux; U; Android 14) gzip",
            stringContext: [
                "osName": "Android",
                "osVersion": "14",
                "hl": "vi",
                "gl": "VN"
            ],
            androidSdkVersion: 34
        ),
        ClientProfile(
            name: "TVHTML5_EMBED",
            clientName: "TVHTML5_SIMPLY_EMBEDDED_PLAYER",
            clientVersion: "2.0",
            userAgent: "Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version",
            stringContext: [
                "hl": "vi",
                "gl": "VN"
            ],
            androidSdkVersion: nil
        )
    ]

    func extract(videoId: String) async throws -> VideoStreamInfo {
        let cleanId = videoId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanId.count == 11 else {
            throw ExtractorError.invalidVideoId
        }

        var lastErrorMessage = "Không thể lấy luồng video từ YouTube."

        for profile in profiles {
            do {
                if let info = try await fetchWithProfile(videoId: cleanId, profile: profile) {
                    return info
                }
            } catch {
                lastErrorMessage = error.localizedDescription
            }
        }

        throw ExtractorError.noPlayableStreams(lastErrorMessage)
    }

    private func fetchWithProfile(videoId: String, profile: ClientProfile) async throws -> VideoStreamInfo? {
        guard let url = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false") else {
            return nil
        }

        var clientDict: [String: Any] = [
            "clientName": profile.clientName,
            "clientVersion": profile.clientVersion
        ]
        for (k, v) in profile.stringContext {
            clientDict[k] = v
        }
        if let sdk = profile.androidSdkVersion {
            clientDict["androidSdkVersion"] = sdk
        }

        var contextDict: [String: Any] = ["client": clientDict]
        if profile.clientName == "TVHTML5_SIMPLY_EMBEDDED_PLAYER" {
            contextDict["thirdParty"] = ["embedUrl": "https://www.youtube.com/"]
        }

        let body: [String: Any] = [
            "videoId": videoId,
            "context": contextDict,
            "contentCheckOk": true,
            "racyCheckOk": true
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(profile.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ExtractorError.networkFailure("HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        if let playability = json["playabilityStatus"] as? [String: Any],
           let status = playability["status"] as? String,
           status != "OK" {
            let reason = (playability["reason"] as? String) ?? "Video không khả dụng (\(status))."
            throw ExtractorError.noPlayableStreams(reason)
        }

        guard let streamingData = json["streamingData"] as? [String: Any] else {
            return nil
        }

        let videoDetails = json["videoDetails"] as? [String: Any]
        let title = (videoDetails?["title"] as? String) ?? "Video YouTube"
        let author = (videoDetails?["author"] as? String) ?? "YouTube"
        let durationSeconds = Int((videoDetails?["lengthSeconds"] as? String) ?? "0") ?? 0
        let thumbURL = parseBestThumbnail(from: videoDetails)

        let muxedFormats = (streamingData["formats"] as? [[String: Any]]) ?? []
        let adaptiveFormats = (streamingData["adaptiveFormats"] as? [[String: Any]]) ?? []

        let options = buildStreamOptions(muxed: muxedFormats, adaptive: adaptiveFormats)
        guard !options.isEmpty else {
            throw ExtractorError.noPlayableStreams("YouTube yêu cầu xác minh chữ ký cho video này (client \(profile.name)).")
        }

        return VideoStreamInfo(
            videoId: videoId,
            title: title,
            author: author,
            durationSeconds: durationSeconds,
            thumbnailURL: thumbURL,
            options: options
        )
    }

    private func parseBestThumbnail(from videoDetails: [String: Any]?) -> URL? {
        guard let thumbObj = videoDetails?["thumbnail"] as? [String: Any],
              let list = thumbObj["thumbnails"] as? [[String: Any]],
              let last = list.last,
              let urlStr = last["url"] as? String else {
            return nil
        }
        return URL(string: urlStr)
    }

    private func buildStreamOptions(muxed: [[String: Any]], adaptive: [[String: Any]]) -> [StreamOption] {
        var options: [StreamOption] = []
        var seenHeights = Set<Int>()

        // 1. Find best M4A audio stream for adaptive video muxing and audio-only download
        let bestAudio = pickBestM4AAudio(from: adaptive)

        // 2. Adaptive H.264 (avc1) video streams (1080p, 720p, 480p, 360p) -> mux with audio
        if let audio = bestAudio {
            let h264Videos = adaptive.compactMap { dict -> (height: Int, url: URL, size: Int64?, label: String)? in
                guard let urlStr = dict["url"] as? String,
                      let url = URL(string: urlStr),
                      let mime = dict["mimeType"] as? String,
                      mime.contains("video/mp4"),
                      mime.contains("avc1"),
                      let height = dict["height"] as? Int,
                      height >= 360 && height <= 1080 else {
                    return nil
                }
                let size = parseContentLength(dict)
                let qLabel = (dict["qualityLabel"] as? String) ?? "\(height)p"
                return (height, url, size, qLabel)
            }
            .sorted { $0.height > $1.height }

            for item in h264Videos {
                // Keep top distinct heights (1080, 720, 480, 360)
                if seenHeights.contains(item.height) { continue }
                seenHeights.insert(item.height)

                let totalSize: Int64? = {
                    if let v = item.size, let a = audio.size { return v + a }
                    return item.size
                }()

                options.append(
                    StreamOption(
                        id: "adaptive-\(item.height)",
                        label: "\(item.label) (MP4)",
                        detail: "Chất lượng cao • Tự ghép Video + Audio",
                        videoURL: item.url,
                        audioURL: audio.url,
                        isAudioOnly: false,
                        height: item.height,
                        estimatedSizeBytes: totalSize
                    )
                )
            }
        }

        // 3. Muxed progressive MP4 formats (ready-to-play single file, fallback or fast download)
        for dict in muxed {
            guard let urlStr = dict["url"] as? String,
                  let url = URL(string: urlStr),
                  let mime = dict["mimeType"] as? String,
                  mime.contains("video/mp4") else {
                continue
            }
            let height = (dict["height"] as? Int) ?? 360
            if seenHeights.contains(height) { continue }
            seenHeights.insert(height)

            let qLabel = (dict["qualityLabel"] as? String) ?? "\(height)p"
            options.append(
                StreamOption(
                    id: "muxed-\(height)",
                    label: "\(qLabel) (MP4 Nhanh)",
                    detail: "Tải trực tiếp 1 file",
                    videoURL: url,
                    audioURL: nil,
                    isAudioOnly: false,
                    height: height,
                    estimatedSizeBytes: parseContentLength(dict)
                )
            )
        }

        options.sort { $0.height > $1.height }

        // 4. Audio-only option (M4A)
        if let audio = bestAudio {
            options.append(
                StreamOption(
                    id: "audio-m4a",
                    label: "Chỉ âm thanh (M4A)",
                    detail: "Nhẹ • Nghe nhạc / Podcast offline",
                    videoURL: audio.url,
                    audioURL: nil,
                    isAudioOnly: true,
                    height: 0,
                    estimatedSizeBytes: audio.size
                )
            )
        }

        return options
    }

    private func pickBestM4AAudio(from adaptive: [[String: Any]]) -> (url: URL, size: Int64?, bitrate: Int)? {
        let candidates = adaptive.compactMap { dict -> (url: URL, size: Int64?, bitrate: Int)? in
            guard let urlStr = dict["url"] as? String,
                  let url = URL(string: urlStr),
                  let mime = dict["mimeType"] as? String,
                  mime.contains("audio/mp4") else {
                return nil
            }
            let bitrate = (dict["bitrate"] as? Int) ?? 0
            return (url, parseContentLength(dict), bitrate)
        }
        return candidates.max { $0.bitrate < $1.bitrate }
    }

    private func parseContentLength(_ dict: [String: Any]) -> Int64? {
        if let str = dict["contentLength"] as? String {
            return Int64(str)
        }
        if let num = dict["contentLength"] as? Int64 {
            return num
        }
        return nil
    }
}
