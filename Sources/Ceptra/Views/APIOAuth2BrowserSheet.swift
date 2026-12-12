import AppKit
import CeptraCore
import SwiftUI
import WebKit

struct APIOAuth2BrowserSessionRequest: Identifiable {
    let id = UUID()
    let config: APIOAuth2Config
    let collectionID: UUID?
    let environmentID: UUID?
    let variables: [String: String]
    let authorizationURL: URL
    let expectedRedirectURI: String
    let expectedState: String
    let pkceVerifier: String?
    let ephemeralSession: Bool
}

/// Embedded `WKWebView` authentication sheet for OAuth 2.0 / OIDC login.
/// Intercepts redirects matching `expectedRedirectURI` before navigation loads — enabling login
/// with ANY pre-registered Redirect URI (including remote URLs like `https://myapp.dev/callback`
/// or `https://oauth.pstmn.io/v1/callback`) without editing Keycloak / IdP Admin settings.
struct APIOAuth2BrowserSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    let session: APIOAuth2BrowserSessionRequest

    @State private var currentURLString: String = ""
    @State private var pageTitle: String = "Sign In"
    @State private var isLoading: Bool = true
    @State private var loadError: String? = nil
    @State private var useEphemeralStore: Bool = false
    @State private var webViewReloadToken: UUID = UUID()
    @State private var hasCapturedCallback: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            // Browser Chrome Header
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: currentURLString.hasPrefix("https://") ? "lock.fill" : "globe")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(currentURLString.hasPrefix("https://") ? CeptraTheme.success : CeptraTheme.warning)
                    Text(pageTitle.isEmpty ? "Identity Provider Sign-In" : pageTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(CeptraTheme.textPrimary)
                        .lineLimit(1)
                }

                // Read-only URL bar
                HStack(spacing: 6) {
                    if isLoading {
                        ProgressView()
                            .controlSize(.mini)
                    }
                    Text(currentURLString.isEmpty ? session.authorizationURL.absoluteString : currentURLString)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(CeptraTheme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(CeptraTheme.canvasBG, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(CeptraTheme.border, lineWidth: 1))

                Button {
                    useEphemeralStore = true
                    loadError = nil
                    webViewReloadToken = UUID()
                } label: {
                    Label("Fresh Session", systemImage: "person.crop.circle.badge.plus")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Reload with an isolated cookie jar to sign into a different account")

                Button {
                    loadError = nil
                    webViewReloadToken = UUID()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Reload login page")

                Button("Cancel") {
                    appState.cancelOAuth2Flow()
                    dismiss()
                }
                .keyboardShortcut(.escape, modifiers: [])
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(CeptraTheme.sidebarBG)
            .overlay(alignment: .bottom) {
                Rectangle().fill(CeptraTheme.border).frame(height: 1)
            }

            if let loadError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(CeptraTheme.warning)
                    Text(loadError)
                        .font(.system(size: 11.5))
                        .foregroundStyle(CeptraTheme.textPrimary)
                        .lineLimit(2)
                    Spacer()
                    Button("Open in System Browser") {
                        NSWorkspace.shared.open(session.authorizationURL)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(CeptraTheme.warning.opacity(0.12))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(CeptraTheme.warning.opacity(0.35)).frame(height: 1)
                }
            }

            // Embedded WKWebView
            OAuth2WKWebViewRepresentable(
                initialURL: session.authorizationURL,
                expectedRedirectURI: session.expectedRedirectURI,
                useEphemeralStore: useEphemeralStore,
                reloadToken: webViewReloadToken,
                onURLChange: { urlStr, title, loading in
                    currentURLString = urlStr
                    if !title.isEmpty { pageTitle = title }
                    isLoading = loading
                },
                onLoadError: { err in
                    loadError = err
                    isLoading = false
                },
                onCallbackCaptured: { callbackURL in
                    guard !hasCapturedCallback else { return }
                    hasCapturedCallback = true
                    appState.completeInAppOAuth2Callback(session: session, callbackURL: callbackURL)
                    dismiss()
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Footer hint
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 10))
                    .foregroundStyle(CeptraTheme.cyan)
                Text("Listening for redirect:")
                    .font(.system(size: 10.5))
                    .foregroundStyle(CeptraTheme.textMuted)
                Text(session.expectedRedirectURI)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(CeptraTheme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                if useEphemeralStore {
                    Text("Private Cookie Jar")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(CeptraTheme.violet)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(CeptraTheme.violet.opacity(0.14), in: Capsule())
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(CeptraTheme.sidebarBG)
            .overlay(alignment: .top) {
                Rectangle().fill(CeptraTheme.border).frame(height: 1)
            }
        }
        .frame(minWidth: 760, minHeight: 620)
        .background(CeptraTheme.canvasBG)
        .onAppear {
            useEphemeralStore = session.ephemeralSession
            currentURLString = session.authorizationURL.absoluteString
        }
    }
}

private struct OAuth2WKWebViewRepresentable: NSViewRepresentable {
    let initialURL: URL
    let expectedRedirectURI: String
    let useEphemeralStore: Bool
    let reloadToken: UUID
    let onURLChange: (String, String, Bool) -> Void
    let onLoadError: (String) -> Void
    let onCallbackCaptured: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            expectedRedirectURI: expectedRedirectURI,
            onURLChange: onURLChange,
            onLoadError: onLoadError,
            onCallbackCaptured: onCallbackCaptured
        )
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = useEphemeralStore ? .nonPersistent() : .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        context.coordinator.lastReloadToken = reloadToken
        context.coordinator.lastEphemeral = useEphemeralStore
        webView.load(URLRequest(url: initialURL))
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.expectedRedirectURI = expectedRedirectURI
        if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            if useEphemeralStore && !context.coordinator.lastEphemeral {
                context.coordinator.lastEphemeral = true
                // Clear cookies/storage for current store before reloading
                let dataTypes = WKWebsiteDataStore.allWebsiteDataTypes()
                webView.configuration.websiteDataStore.removeData(ofTypes: dataTypes, modifiedSince: .distantPast) {
                    DispatchQueue.main.async {
                        webView.load(URLRequest(url: initialURL))
                    }
                }
            } else {
                webView.load(URLRequest(url: initialURL))
            }
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var expectedRedirectURI: String
        var lastReloadToken: UUID = UUID()
        var lastEphemeral: Bool = false
        private let onURLChange: (String, String, Bool) -> Void
        private let onLoadError: (String) -> Void
        private let onCallbackCaptured: (URL) -> Void
        private var captured = false

        init(
            expectedRedirectURI: String,
            onURLChange: @escaping (String, String, Bool) -> Void,
            onLoadError: @escaping (String) -> Void,
            onCallbackCaptured: @escaping (URL) -> Void
        ) {
            self.expectedRedirectURI = expectedRedirectURI
            self.onURLChange = onURLChange
            self.onLoadError = onLoadError
            self.onCallbackCaptured = onCallbackCaptured
        }

        private func checkAndCapture(_ url: URL?) -> Bool {
            guard !captured, let url else { return false }
            guard APIOAuth2Manager.matchesRedirectURI(candidate: url, expectedRedirectURI: expectedRedirectURI) else {
                return false
            }
            // Only intercept when query/fragment carries OAuth result parameters (code / access_token / error)
            let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let hasQueryResult = (comps?.queryItems ?? []).contains(where: {
                $0.name == "code" || $0.name == "error" || $0.name == "access_token"
            })
            let frag = comps?.fragment ?? ""
            let hasFragResult = frag.contains("access_token=") || frag.contains("code=") || frag.contains("error=")
            guard hasQueryResult || hasFragResult else { return false }

            captured = true
            DispatchQueue.main.async { [weak self] in
                self?.onCallbackCaptured(url)
            }
            return true
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if checkAndCapture(navigationAction.request.url) {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
            if checkAndCapture(webView.url) {
                webView.stopLoading()
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            let urlStr = webView.url?.absoluteString ?? ""
            let title = webView.title ?? ""
            DispatchQueue.main.async { [weak self] in
                self?.onURLChange(urlStr, title, true)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if checkAndCapture(webView.url) { return }
            let urlStr = webView.url?.absoluteString ?? ""
            let title = webView.title ?? ""
            DispatchQueue.main.async { [weak self] in
                self?.onURLChange(urlStr, title, false)
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let nsErr = error as NSError
            // Check failing URL too in case a custom/unreachable redirect URI failed before decidePolicy
            if let failingURL = nsErr.userInfo[NSURLErrorFailingURLErrorKey] as? URL, checkAndCapture(failingURL) {
                return
            }
            // Ignore intentional cancellations (code 102 WebKitErrorFrameLoadInterruptedByPolicyChange or NSURLErrorCancelled)
            if nsErr.code == NSURLErrorCancelled || (nsErr.domain == "WebKitErrorDomain" && nsErr.code == 102) {
                return
            }
            DispatchQueue.main.async { [weak self] in
                self?.onLoadError(error.localizedDescription)
            }
        }
    }
}
