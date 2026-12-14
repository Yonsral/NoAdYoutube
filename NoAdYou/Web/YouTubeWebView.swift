import SwiftUI
import WebKit
import Combine

@MainActor
final class YouTubeWebViewModel: ObservableObject {
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var isLoading = false
    @Published var currentVideoId: String?
    @Published var currentVideoTitle: String = ""
    @Published var currentURL: URL = URL(string: "https://m.youtube.com")!
    @Published var blockedAdsCount: Int = 0

    weak var webView: WKWebView?

    func goBack() {
        webView?.goBack()
    }

    func goForward() {
        webView?.goForward()
    }

    func reload() {
        webView?.reload()
    }

    func goHome() {
        if let url = URL(string: "https://m.youtube.com") {
            webView?.load(URLRequest(url: url))
        }
    }

    func applyScripts(from settings: AppSettings) {
        guard let webView else { return }
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()

        let scriptSource = YouTubeScripts.buildUserScript(
            adBlockEnabled: settings.adBlockEnabled,
            backgroundPlayEnabled: settings.backgroundPlayEnabled,
            autoSkipAds: settings.autoSkipAds
        )
        let userScript = WKUserScript(
            source: scriptSource,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        controller.addUserScript(userScript)
    }

    func clearWebsiteData() {
        let dataStore = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        dataStore.fetchDataRecords(ofTypes: types) { records in
            dataStore.removeData(ofTypes: types, for: records) {
                Task { @MainActor in
                    self.goHome()
                }
            }
        }
    }
}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?

    init(delegate: WKScriptMessageHandler) {
        self.delegate = delegate
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

struct YouTubeWebView: UIViewRepresentable {
    @ObservedObject var viewModel: YouTubeWebViewModel
    @ObservedObject var settings: AppSettings

    func makeCoordinator() -> Coordinator {
        Coordinator(viewModel: viewModel)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsAirPlayForMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.websiteDataStore = .default()

        let contentController = WKUserContentController()
        contentController.add(WeakScriptMessageHandler(delegate: context.coordinator), name: "noAdYouBridge")

        let scriptSource = YouTubeScripts.buildUserScript(
            adBlockEnabled: settings.adBlockEnabled,
            backgroundPlayEnabled: settings.backgroundPlayEnabled,
            autoSkipAds: settings.autoSkipAds
        )
        contentController.addUserScript(
            WKUserScript(source: scriptSource, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        )
        config.userContentController = contentController

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .automatic
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"

        viewModel.webView = webView

        if let homeURL = URL(string: "https://m.youtube.com") {
            webView.load(URLRequest(url: homeURL))
        }

        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.viewModel = viewModel
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        var viewModel: YouTubeWebViewModel

        private let blockedAdHosts = [
            "doubleclick.net",
            "googleadservices.com",
            "googlesyndication.com",
            "adservice.google.com"
        ]

        init(viewModel: YouTubeWebViewModel) {
            self.viewModel = viewModel
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            Task { @MainActor in
                self.viewModel.isLoading = true
                self.syncNavState(webView)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                self.viewModel.isLoading = false
                self.syncNavState(webView)
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            Task { @MainActor in
                self.viewModel.isLoading = false
                self.syncNavState(webView)
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }

            let scheme = url.scheme?.lowercased() ?? ""
            if scheme == "youtube" || scheme == "vnd.youtube" || scheme == "itms-apps" {
                decisionHandler(.cancel)
                return
            }

            if let host = url.host?.lowercased(),
               blockedAdHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
                Task { @MainActor in
                    self.viewModel.blockedAdsCount += 1
                }
                decisionHandler(.cancel)
                return
            }

            decisionHandler(.allow)
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                webView.load(URLRequest(url: url))
            }
            return nil
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "noAdYouBridge",
                  let dict = message.body as? [String: Any],
                  let type = dict["type"] as? String else {
                return
            }

            Task { @MainActor in
                switch type {
                case "adBlocked":
                    self.viewModel.blockedAdsCount += 1
                case "videoChanged":
                    let videoId = (dict["videoId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let title = (dict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let urlString = dict["url"] as? String ?? ""

                    self.viewModel.currentVideoId = videoId.isEmpty ? nil : videoId
                    self.viewModel.currentVideoTitle = title
                    if let parsedURL = URL(string: urlString) {
                        self.viewModel.currentURL = parsedURL
                    }
                    if let webView = self.viewModel.webView {
                        self.syncNavState(webView)
                    }
                default:
                    break
                }
            }
        }

        @MainActor
        private func syncNavState(_ webView: WKWebView) {
            viewModel.canGoBack = webView.canGoBack
            viewModel.canGoForward = webView.canGoForward
            if let url = webView.url {
                viewModel.currentURL = url
            }
        }
    }
}
