import SwiftUI
import WebKit

/// Video işleme ekranı: TelemetriGo web uygulaması (göstergeler + dışa aktarma).
/// Kayıt sekmesindeki GPX buraya aktarılır; oluşturulan video paylaşım ekranıyla kaydedilir.
struct VideoTab: View {
    @EnvironmentObject var model: AppModel
    var mode: String = "live"
    var lead: Activity? = nil
    var body: some View {
        WebView(pending: $model.pendingGpx, actsJSON: Self.actsJSON(model.activity, lead: lead), mode: mode, lead: lead).background(Color.black.ignoresSafeArea()).environment(\.colorScheme, .dark)
    }
}

extension VideoTab {
    /// Son aktiviteler: video editöründe "aktivite kartı" olarak kullanılır.
    static func actsJSON(_ act: ActivityRecorder, lead: Activity?) -> String {
        var all = act.activities
        if let l = lead { all.removeAll { $0.id == l.id }; all.insert(l, at: 0) }   // seçilen aktivite ilk kart olur
        let list: [[String: Any]] = all.prefix(6).map { a in
            var d: [String: Any] = ["name": a.type.title(a.start), "type": a.type.rawValue, "gpx": act.gpxText(a)]
            if a.manual == true { d["manual"] = ["dist": a.distance, "moving": a.moving]; d["steps"] = NSNull(); d["kcal"] = a.kcalManual.map { Int($0.rounded()) } ?? NSNull() }
            else if a.distance > 0 && a.moving > 0 { d["fix"] = ["dist": a.distance, "moving": a.moving, "gain": a.gain, "max": min(a.maxSpeed, a.type.maxPlausible)] }   // kartta da uygulamanın değerleri
            return d
        }
        guard let d = safeJSON(list), let s = String(data: d, encoding: .utf8) else { return "[]" }
        return s
    }
}

struct WebView: UIViewRepresentable {
    @Binding var pending: (name: String, text: String)?
    var actsJSON: String = "[]"
    var mode: String = "live"
    var lead: Activity? = nil
    var home: URL { URL(string: "https://telemetrigo.rahimov.tr/?app=1&mode=\(mode)")! }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.applicationNameForUserAgent = "TelemetriGoApp/1.0"
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.websiteDataStore = .default()
        cfg.userContentController.addUserScript(WKUserScript(source: "window.__TG_ACTS = \(actsJSON);" + (lead != nil ? " window.__TG_LEAD = true;" : ""), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = context.coordinator
        wv.uiDelegate = context.coordinator
        wv.isOpaque = false
        wv.backgroundColor = .black
        wv.scrollView.backgroundColor = .black
        wv.allowsLinkPreview = false
        wv.scrollView.pinchGestureRecognizer?.isEnabled = false
        wv.scrollView.bouncesZoom = false
        let rc = UIRefreshControl()
        rc.addTarget(context.coordinator, action: #selector(Coordinator.reload(_:)), for: .valueChanged)
        wv.scrollView.refreshControl = rc
        context.coordinator.web = wv
        wv.load(URLRequest(url: home, cachePolicy: .reloadRevalidatingCacheData))  // her açılışta güncel sürümü kontrol et
        return wv
    }

    func updateUIView(_ wv: WKWebView, context: Context) {
        if let p = pending {
            context.coordinator.deliver(p)
            DispatchQueue.main.async { pending = nil }
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
        weak var web: WKWebView?
        private var loaded = false
        private var queued: (name: String, text: String)?
        private var dest: URL?

        @objc func reload(_ rc: UIRefreshControl) { web?.reloadFromOrigin(); rc.endRefreshing() }

        /// GPX'i web uygulamasına ver (sayfa yüklenmediyse yüklenince)
        func deliver(_ p: (name: String, text: String)) {
            guard loaded, let web else { queued = p; return }
            guard let data = safeJSON(["name": p.name, "gpx": p.text]),
                  let json = String(data: data, encoding: .utf8) else { return }
            web.evaluateJavaScript("window.TelemetriGo && window.TelemetriGo.receiveGpx(\(json));")
        }

        func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) {
            loaded = true
            if let q = queued { queued = nil; deliver(q) }
        }
        func webView(_ w: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { loaded = false }
        func webView(_ w: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let html = """
            <html><head><meta name=viewport content="width=device-width,initial-scale=1"></head>
            <body style="background:#0b0d12;color:#f2f4f8;font:17px -apple-system;padding:40px 24px;text-align:center">
            <h2>Bağlantı yok</h2><p style="color:#8b93a7">Video ekranı internetten açılıyor. İnternete bağlanıp sayfayı aşağı çekerek yenile.</p></body></html>
            """
            w.loadHTMLString(html, baseURL: nil)
        }

        // Dış bağlantılar Safari'de açılsın
        func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, preferences: WKWebpagePreferences,
                     decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
            if a.shouldPerformDownload { decisionHandler(.download, preferences); return }
            if let u = a.request.url, a.navigationType == .linkActivated, let h = u.host, !h.hasSuffix("rahimov.tr"), !h.hasSuffix("github.io") {
                UIApplication.shared.open(u); decisionHandler(.cancel, preferences); return
            }
            decisionHandler(.allow, preferences)
        }
        func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            decisionHandler(r.canShowMIMEType ? .allow : .download)
        }
        func webView(_ w: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
        func webView(_ w: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }

        // MARK: İndirme → paylaşım ekranı (Videoyu Kaydet)
        func download(_ d: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(suggestedFilename.isEmpty ? "KROVA.mp4" : suggestedFilename)
            try? FileManager.default.removeItem(at: url)
            dest = url; completionHandler(url)
        }
        func downloadDidFinish(_ d: WKDownload) {
            guard let url = dest, let web else { return }
            let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            vc.popoverPresentationController?.sourceView = web
            web.window?.rootViewController?.topMost.present(vc, animated: true)
        }
        func download(_ d: WKDownload, didFailWithError error: Error, resumeData: Data?) {
            web?.evaluateJavaScript("alert('Video kaydedilemedi: ' + \(String(reflecting: error.localizedDescription)))")
        }

        // MARK: Sayfa uyarıları (alert/confirm)
        func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping () -> Void) {
            let a = UIAlertController(title: nil, message: m, preferredStyle: .alert)
            a.addAction(UIAlertAction(title: L("Tamam"), style: .default) { _ in completionHandler() })
            if let top = w.window?.rootViewController?.topMost { top.present(a, animated: true) } else { completionHandler() }
        }
    }
}

extension UIViewController {
    var topMost: UIViewController { presentedViewController?.topMost ?? self }
}
