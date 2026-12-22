import AppKit
import UnboundCore
import UnboundRendering
import WebKit

/// Disposable candidate. Exactly one generated main-frame load per web view.
@MainActor
public final class WebReaderTrial: NSView, ReadingSurface, WKNavigationDelegate {
    public private(set) var ready = false
    public private(set) var failed = false
    private(set) var deniedNavigations = 0
    public private(set) var web: WKWebView?
    public var onOriginal: ((Int) -> Void)?
    private weak var owner: WindowSession?
    private var slice: ReadingSlice?
    private var loaded = false

    public init(frame: NSRect, owner: WindowSession) {
        self.owner = owner
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    public func display(_ slice: ReadingSlice, scheme: Scheme, increasedContrast: Bool) throws {
        guard let owner else { throw ReadingError.closed }
        let flow = try owner.read(slice)
        let style = try owner.perform(.read).style
        let colors = style.palette.colors(system: scheme, increasedContrast: increasedContrast)
        let html = try LocalHTML.render(flow, style: style, colors: colors, permit: owner.permit())
        try owner.bind(self, to: slice.revision)
        clearReading()
        self.slice = slice
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.allowsAirPlayForMediaPlayback = false
        config.mediaTypesRequiringUserActionForPlayback = .all
        let view = WKWebView(frame: bounds, configuration: config)
        view.isHidden = true
        view.isInspectable = false
        view.underPageBackgroundColor = NSColor(readerRGB: colors.canvas)
        view.navigationDelegate = self
        view.autoresizingMask = [.width, .height]
        web = view
        addSubview(view)
        view.loadHTMLString(html, baseURL: nil)
    }

    public func find(_ string: String) async throws -> Bool {
        guard let owner else { throw ReadingError.closed }
        _ = try owner.permit()
        guard ready, let web, let slice else { throw ReadingError.empty }
        _ = try owner.read(slice)
        let result = try await web.find(string, configuration: WKFindConfiguration())
        try Task.checkCancellation()
        _ = try owner.read(slice)
        guard self.web === web else { throw ReadingError.stale }
        return result.matchFound
    }

    public func clearReading() {
        slice = nil
        web?.isHidden = true
        web?.navigationDelegate = nil
        web?.stopLoading()
        web?.removeFromSuperview()
        web = nil
        ready = false
        failed = false
        loaded = false
    }

    public func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async
        -> WKNavigationActionPolicy
    {
        guard webView === web, action.targetFrame?.isMainFrame == true,
            let owner, let slice, let flow = try? owner.read(slice),
            let destination = action.request.url?.absoluteString
        else { return .cancel }
        if !loaded && action.navigationType == .other && destination == "about:blank" {
            loaded = true
            return .allow
        }
        if ready && action.navigationType == .linkActivated,
            let item = flow.items.first(where: {
                $0.warning != nil && destination == "about:blank#original-\($0.page)"
            })
        {
            onOriginal?(item.page)
        }
        deniedNavigations += 1
        return .cancel
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === web, let owner, let slice, (try? owner.read(slice)) != nil else { return }
        ready = true
        webView.isHidden = false
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        if webView === web { failed = true }
    }

    public func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: any Error
    ) {
        if webView === web { failed = true }
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === web {
            clearReading()
            failed = true
        }
    }
}
