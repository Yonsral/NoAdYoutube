import SwiftUI
import WebKit

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var downloadManager: DownloadManager
    @EnvironmentObject private var offlinePlayer: OfflinePlayerManager

    @State private var showClearDownloadsConfirm = false
    @State private var showClearWebCacheAlert = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Trình chặn quảng cáo & Phát nền") {
                    Toggle("Chặn quảng cáo YouTube", isOn: $settings.adBlockEnabled)
                    Toggle("Tự động tua / Skip nếu lọt QC", isOn: $settings.autoSkipAds)
                        .disabled(!settings.adBlockEnabled)
                    Toggle("Phát nền khi tắt màn hình", isOn: $settings.backgroundPlayEnabled)
                }

                Section("Lưu trữ & Dữ liệu") {
                    HStack {
                        Text("Dung lượng video offline")
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: downloadManager.totalStorageBytes, countStyle: .file))
                            .foregroundStyle(.secondary)
                    }

                    Button("Xóa cache & cookies trình duyệt") {
                        let dataStore = WKWebsiteDataStore.default()
                        let types = WKWebsiteDataStore.allWebsiteDataTypes()
                        dataStore.fetchDataRecords(ofTypes: types) { records in
                            dataStore.removeData(ofTypes: types, for: records) {
                                Task { @MainActor in
                                    showClearWebCacheAlert = true
                                }
                            }
                        }
                    }

                    Button("Xóa toàn bộ video đã tải", role: .destructive) {
                        showClearDownloadsConfirm = true
                    }
                    .disabled(downloadManager.downloadedVideos.isEmpty)
                }

                Section("Thông tin") {
                    HStack {
                        Text("Ứng dụng")
                        Spacer()
                        Text("NoAdYou v1.0.0")
                            .foregroundStyle(.secondary)
                    }
                    Text("Khi thay đổi cài đặt chặn quảng cáo hoặc phát nền, trang YouTube sẽ tự tải lại để áp dụng script mới.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Cài đặt")
            .alert("Đã xóa cache", isPresented: $showClearWebCacheAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Cookies và dữ liệu duyệt web đã được dọn sạch.")
            }
            .confirmationDialog(
                "Xóa toàn bộ video offline?",
                isPresented: $showClearDownloadsConfirm,
                titleVisibility: .visible
            ) {
                Button("Xóa tất cả", role: .destructive) {
                    offlinePlayer.stop()
                    downloadManager.deleteAllVideos()
                }
                Button("Hủy", role: .cancel) {}
            }
        }
    }
}
