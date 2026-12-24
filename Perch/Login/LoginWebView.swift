import Foundation
import SwiftUI
import WebKit
import XKit

/// Discards the login web store after a session was captured, so its cookies do not
/// linger in memory. The only web usage is X, and a fresh non-persistent store is made
/// for every attempt, so nothing is ever written to disk.
@MainActor
enum XLoginCookies {
    static func clear(store: WKWebsiteDataStore) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                             modifiedSince: Date.distantPast) {
                continuation.resume(returning: ())
            }
        }
    }
}

/// Loads x.com's login flow in a non-persistent WKWebView. When the session cookies
/// (`auth_token`, `ct0`) appear and X has left the login flow, they are handed back and
/// the web data is discarded, so the only copy of the session lives in the Keychain.
struct LoginWebView: UIViewRepresentable {
    let onCredentials: (XCredentials) -> Void
    @Binding var status: String

    /// Safari's user agent follows the OS: X gates features and its "unsupported browser"
    /// wall on the version, and a hard-coded string rots silently.
    static var mobileSafariUA: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let os = "\(v.majorVersion)_\(v.minorVersion)"
        let safari = "\(v.majorVersion).\(v.minorVersion)"
        return "Mozilla/5.0 (iPhone; CPU iPhone OS \(os) like Mac OS X) AppleWebKit/605.1.15 "
            + "(KHTML, like Gecko) Version/\(safari) Mobile/15E148 Safari/604.1"
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: config)
        web.customUserAgent = Self.mobileSafariUA
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = true
        // For a non-persistent store the observer must be added after the web view is
        // created (that is when its cookie store is wired up). Do not move this earlier.
        config.websiteDataStore.httpCookieStore.add(context.coordinator)
        context.coordinator.webView = web
        context.coordinator.start()
        web.load(URLRequest(url: URL(string: "https://x.com/i/flow/login")!))
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.stop()
        uiView.configuration.websiteDataStore.httpCookieStore.remove(coordinator)
        uiView.stopLoading()
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKHTTPCookieStoreObserver {
        let parent: LoginWebView
        weak var webView: WKWebView?
        private var finished = false
        private var pendingCheck: DispatchWorkItem?
        private var poll: Timer?
        private var candidateCookie: String?
        private var candidateSince: Date?
        /// Google was tapped: what the status says about it stays until another page opens.
        private var explainsGoogle = false

        init(_ parent: LoginWebView) { self.parent = parent }

        /// X's login is a single-page flow: the final step can be a client-side route
        /// change with no `didFinish`, and `cookiesDidChange` is not reliable (WebKit
        /// bug 188995). The poll reads the live URL and cookie store, so completion
        /// does not depend on either notification arriving.
        func start() {
            guard poll == nil else { return }
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.check() }
            RunLoop.main.add(timer, forMode: .common)
            poll = timer
        }

        /// Stops every trigger: the sheet was closed or the session was captured.
        func stop() {
            finished = true
            pendingCheck?.cancel()
            pendingCheck = nil
            poll?.invalidate()
            poll = nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            scheduleCheck()
        }

        func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
            scheduleCheck()
        }

        /// Provider buttons ("Continue with Apple/Google") open an OAuth window. Without
        /// this handler WKWebView cancels new-window requests and the tap looks dead; run
        /// the flow in this web view so it shares the one non-persistent cookie store.
        func webView(_ webView: WKWebView,
                     createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
            }
            return nil
        }

        /// Google refuses OAuth inside an embedded web view (`disallowed_useragent`): stop
        /// the request and say what works instead of leaving an error page.
        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let host = navigationAction.request.url?.host?.lowercased() ?? ""
            if host == "accounts.google.com" || host.hasSuffix(".accounts.google.com") {
                explainsGoogle = true
                parent.status = "Google sign-in isn't available in this app. Use your X email and password instead."
                decisionHandler(.cancel)
                return
            }
            // Not for the page's own frames, which load things all the time.
            if navigationAction.targetFrame?.isMainFrame == true { explainsGoogle = false }
            decisionHandler(.allow)
        }

        /// Debounced: X sets ct0 again right after login, so wait for cookies to settle.
        private func scheduleCheck() {
            pendingCheck?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.check() }
            pendingCheck = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
        }

        private func check() {
            guard !finished, let store = webView?.configuration.websiteDataStore.httpCookieStore else { return }
            store.getAllCookies { [weak self] cookies in
                DispatchQueue.main.async { self?.process(cookies) }
            }
        }

        private func process(_ cookies: [HTTPCookie]) {
            guard !finished, webView != nil else { return }
            // Exact domains or their subdomains: `hasSuffix("x.com")` also matched
            // e.g. "netflix.com".
            let xCookies = cookies.filter {
                let d = $0.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                return d == "x.com" || d.hasSuffix(".x.com") || d == "twitter.com" || d.hasSuffix(".twitter.com")
            }
            func value(_ name: String) -> String? { xCookies.first { $0.name == name }?.value }
            guard let auth = value("auth_token"), let ct0 = value("ct0") else {
                candidateCookie = nil
                candidateSince = nil
                if !explainsGoogle { parent.status = "Log in as you always do. This page closes by itself." }
                return
            }
            let creds = XCredentials(authToken: auth, ct0: ct0, twid: value("twid"))
            guard creds.looksValid else { return }
            let path = webView?.url?.path ?? ""
            // Wait until X has left the login flow, so ct0 is the post-login value.
            if path.contains("/flow/") || path.contains("/login") || path.contains("/account/") {
                candidateCookie = nil
                candidateSince = nil
                parent.status = "Finishing login…"
                return
            }
            // The cookie pair must stay unchanged for a moment: X rotates ct0 again just
            // after login completes, and capturing the earlier value would 403 later.
            let header = creds.cookieHeader
            if candidateCookie != header {
                candidateCookie = header
                candidateSince = Date()
                parent.status = "Finishing login…"
                return
            }
            guard let since = candidateSince, Date().timeIntervalSince(since) >= 1.0 else {
                parent.status = "Finishing login…"
                return
            }
            finish(with: creds)
        }

        private func finish(with creds: XCredentials) {
            guard !finished else { return }
            stop()
            parent.status = "Logged in."
            parent.onCredentials(creds)
            // Discard the web session now that the cookies are in the Keychain.
            if let store = webView?.configuration.websiteDataStore {
                Task { @MainActor in await XLoginCookies.clear(store: store) }
            }
        }
    }
}

struct LoginSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var toasts: ToastCenter
    @State private var status = "Loading x.com…"
    @State private var verifying = false
    @State private var problem: String?
    @State private var attempt = 0
    /// Verifies the session; returns nil when it worked (the sheet closes), else the
    /// message to show while the sheet stays open.
    let onDone: (XCredentials) async -> String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                statusLine
                LoginWebView(onCredentials: handle, status: $status)
                    .id(attempt)
            }
            .navigationTitle("Log in to X")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private var statusLine: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !status.isEmpty {
                Text(status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let problem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try again", action: retry)
                    .quietAction()
                    .disabled(verifying)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private func handle(_ creds: XCredentials) {
        guard !verifying else { return }
        verifying = true
        problem = nil
        status = "Checking the session with X…"
        Task { @MainActor in
            let message = await onDone(creds)
            verifying = false
            if let message {
                problem = message
                status = ""
            } else {
                toasts.show("Logged in")
                dismiss()
            }
        }
    }

    private func retry() {
        problem = nil
        status = "Loading x.com…"
        attempt += 1
    }
}

struct ManualLoginView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var toasts: ToastCenter
    @State private var pasted = ""
    @State private var authToken = ""
    @State private var ct0 = ""
    @State private var twid = ""
    @State private var verifying = false
    @State private var problem: String?
    /// Verifies the session; nil = worked (the view closes), else the message to show.
    let onDone: (XCredentials) async -> String?

    private var parsed: XCredentials? { PastedCookies.parse(pasted) }

    private var manual: XCredentials {
        XCredentials(authToken: authToken, ct0: ct0, twid: twid.isEmpty ? nil : twid)
    }

    private var candidate: XCredentials? {
        if let parsed { return parsed }
        return manual.looksValid ? manual : nil
    }

    var body: some View {
        Form {
            Section {
                TextField("auth_token=…; ct0=…; twid=…", text: $pasted, axis: .vertical)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .lineLimit(2...5)
                if !pasted.isEmpty {
                    if let found = parsed {
                        Label("Found auth_token and ct0" + (found.twid == nil ? "" : ", and twid"),
                              systemImage: "checkmark.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(.green)
                    } else {
                        Text("Need both auth_token and ct0. A cookie header, one name=value per line, or JSON works.")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
            } header: {
                Text("Paste")
            } footer: {
                Text("On a computer, open x.com while logged in, then copy the sign-in cookies from your browser's developer tools. They are kept in this iPhone's Keychain and sent to your Watch by Apple's Watch Connectivity.")
            }
            Section {
                SecureField("auth_token", text: $authToken)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("ct0", text: $ct0)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("twid (optional, e.g. u%3D12345)", text: $twid)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Or enter them separately")
            }
            Section {
                Button(verifying ? "Checking with X…" : "Save") {
                    guard let creds = candidate else { return }
                    verifying = true
                    problem = nil
                    Task { @MainActor in
                        let result = await onDone(creds)
                        verifying = false
                        if let result {
                            problem = result
                        } else {
                            toasts.show("Logged in")
                            dismiss()
                        }
                    }
                }
                .disabled(candidate == nil || verifying)
                if let problem {
                    Text(problem).font(.footnote).foregroundStyle(.orange)
                }
            } footer: {
                if pasted.isEmpty && !authToken.isEmpty && !manual.looksValid {
                    Text("auth_token should be ~40 hex characters, ct0 at least 32.")
                }
            }
        }
        .navigationTitle("Paste cookies")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        }
    }
}

extension AppModel.LoginOutcome {
    /// What the login sheet shows; nil = verified, close the sheet.
    var message: String? {
        switch self {
        case .verified: return nil
        case .rejected: return "X didn't accept that login. Please try again."
        case .unverified(.network):
            return "Your account is saved, but X couldn't be reached to check it. You can close this page: Perch checks again by itself."
        case .unverified(let error):
            return "Your account is saved, but not checked yet. " + FriendlyError(error).message
        }
    }
}
