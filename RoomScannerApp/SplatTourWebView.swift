import SwiftUI
import WebKit

struct SplatTourWebView: UIViewRepresentable {
    let asset: SplatTourAsset

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.navigationDelegate = context.coordinator
        load(asset, in: webView)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        load(asset, in: webView)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    private func load(_ asset: SplatTourAsset, in webView: WKWebView) {
        guard webView.url != viewerURL(for: asset) else { return }
        webView.loadFileURL(viewerURL(for: asset), allowingReadAccessTo: asset.readAccessURL)
    }

    private func viewerURL(for asset: SplatTourAsset) -> URL {
        var components = URLComponents(url: asset.viewerIndexURL, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "content", value: asset.contentURL.lastPathComponent),
            URLQueryItem(name: "settings", value: asset.settingsURL.lastPathComponent),
            URLQueryItem(name: "poster", value: asset.posterURL?.lastPathComponent)
        ].compactMap { item in
            item.value == nil ? nil : item
        }
        return components?.url ?? asset.viewerIndexURL
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            print("SuperSplat viewer navigation failed: \(error.localizedDescription)")
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            print("SuperSplat viewer provisional navigation failed: \(error.localizedDescription)")
        }
    }
}
