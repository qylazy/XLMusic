import AppKit
import WebKit

@MainActor
final class NeteaseVerification: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler,
  NSWindowDelegate
{
  struct Attempt: Equatable {
    private let value: String

    init?(_ arguments: [String: Any]) {
      guard arguments.count == 2, arguments["provider"] as? String == "netease",
            let value = arguments["attempt"] as? String, value.utf8.count == 32,
            value.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
        return nil
      }
      self.value = value
    }
  }

  private final class Session {
    let attempt: Attempt
    let pageURL: URL
    let webView: WKWebView
    let reply: CheckedContinuation<String?, Error>
    let loadDeadline: UInt64
    let deadline: UInt64
    var window: NSWindow?
    var navigation: WKNavigation?
    var startedNavigation = false
    var committedPage = false
    var ready = false
    var interacted = false
    var timeout: Task<Void, Never>?

    init(
      attempt: Attempt, pageURL: URL, webView: WKWebView, reply: CheckedContinuation<String?, Error>,
      loadDeadline: UInt64, deadline: UInt64
    ) {
      self.attempt = attempt
      self.pageURL = pageURL
      self.webView = webView
      self.reply = reply
      self.loadDeadline = loadDeadline
      self.deadline = deadline
    }
  }

  private static let channelName = "neteaseVerification"
  private static let scheme = "xlmusic-verification"
  private static let unavailable = AccountFailure(
    code: "verification_unavailable", message: "暂时无法完成网易云音乐安全验证，请重试")

  private let pageHTML: (String) -> String
  private let present: (WKWebView, NSWindowDelegate) -> NSWindow?
  private let loadTimeout: UInt64
  private let attemptTimeout: UInt64
  private var active: Session?

  override convenience init() {
    self.init(pageHTML: Self.html, present: Self.showWindow, loadTimeout: 30, attemptTimeout: 120)
  }

  init(
    pageHTML: @escaping (String) -> String,
    present: @escaping (WKWebView, NSWindowDelegate) -> NSWindow?,
    loadTimeout: TimeInterval, attemptTimeout: TimeInterval
  ) {
    self.pageHTML = pageHTML
    self.present = present
    self.loadTimeout = UInt64(min(loadTimeout, attemptTimeout) * 1_000_000_000)
    self.attemptTimeout = UInt64(attemptTimeout * 1_000_000_000)
  }

  func verify(_ attempt: Attempt) async throws -> String? {
    guard active == nil else { throw Self.unavailable }
    return try await withCheckedThrowingContinuation { reply in
      let nonce = UUID().uuidString
      let pageURL = URL(string: "\(Self.scheme)://local/index.html")!
      let configuration = WKWebViewConfiguration()
      configuration.websiteDataStore = .nonPersistent()
      configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
      configuration.setURLSchemeHandler(
        LocalPage(url: pageURL, html: pageHTML(nonce)), forURLScheme: Self.scheme)
      let content = configuration.userContentController
      content.add(self, contentWorld: .page, name: Self.channelName)
      content.add(self, contentWorld: .defaultClient, name: Self.channelName)
      content.addUserScript(WKUserScript(
        source: Self.interactionScript, injectionTime: .atDocumentStart, forMainFrameOnly: true,
        in: .defaultClient))

      let webView = WKWebView(frame: .zero, configuration: configuration)
      webView.navigationDelegate = self
      webView.uiDelegate = self
      let startedAt = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
      let session = Session(
        attempt: attempt, pageURL: pageURL, webView: webView, reply: reply,
        loadDeadline: startedAt + loadTimeout, deadline: startedAt + attemptTimeout)
      active = session
      session.window = present(webView, self)
      scheduleTimeout(for: session, after: loadTimeout)
      session.navigation = webView.load(URLRequest(url: pageURL))
      if session.navigation == nil { finish(session, with: .failure(Self.unavailable)) }
    }
  }

  func cancel(_ attempt: Attempt) {
    guard let session = active, session.attempt == attempt else { return }
    finish(session, with: .success(nil))
  }

  private func scheduleTimeout(for session: Session, after nanoseconds: UInt64) {
    session.timeout?.cancel()
    session.timeout = Task { [weak self, weak session] in
      do {
        try await Task.sleep(nanoseconds: nanoseconds)
      } catch {
        return
      }
      guard let session else { return }
      self?.finish(session, with: .failure(Self.unavailable))
    }
  }

  private func finish(_ session: Session, with result: Result<String?, Error>) {
    guard active === session else { return }
    active = nil
    session.timeout?.cancel()
    session.webView.navigationDelegate = nil
    session.webView.uiDelegate = nil
    let content = session.webView.configuration.userContentController
    content.removeScriptMessageHandler(forName: Self.channelName, contentWorld: .page)
    content.removeScriptMessageHandler(forName: Self.channelName, contentWorld: .defaultClient)
    content.removeAllUserScripts()
    session.webView.stopLoading()
    if let window = session.window {
      window.delegate = nil
      window.contentView = nil
      window.close()
      session.window = nil
    }
    session.reply.resume(with: result)
  }

  func windowWillClose(_ notification: Notification) {
    guard let session = active, let window = notification.object as? NSWindow,
          session.window === window else { return }
    window.contentView = nil
    session.window = nil
    finish(session, with: .success(nil))
  }

  private static func showWindow(_ webView: WKWebView, delegate: NSWindowDelegate) -> NSWindow {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 420, height: 350),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.tabbingMode = .disallowed
    window.title = "网易云音乐安全验证"
    window.contentView = webView
    window.delegate = delegate
    window.center()
    window.makeKeyAndOrderFront(nil)
    return window
  }

  func webView(
    _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    guard let session = active, session.webView === webView, let frame = action.targetFrame,
          !action.shouldPerformDownload else { return decisionHandler(.cancel) }
    if !frame.isMainFrame {
      return decisionHandler(Self.isLocalFrame(action.request.url) ? .allow : .cancel)
    }
    guard !session.startedNavigation, action.request.url == session.pageURL else {
      return decisionHandler(.cancel)
    }
    session.startedNavigation = true
    decisionHandler(.allow)
  }

  func webView(
    _ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
    decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
  ) {
    guard let session = active, session.webView === webView, response.canShowMIMEType else {
      return decisionHandler(.cancel)
    }
    let url = response.response.url
    let allowed = response.isForMainFrame
      ? !session.committedPage && url == session.pageURL
      : Self.isLocalFrame(url)
    decisionHandler(allowed ? .allow : .cancel)
  }

  private static func isLocalFrame(_ url: URL?) -> Bool {
    url?.absoluteString == "about:blank" || url?.absoluteString == "about:srcdoc"
  }

  func webView(
    _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
    for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
  ) -> WKWebView? { nil }

  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
    guard let session = active, session.webView === webView,
          navigation === session.navigation, webView.url == session.pageURL else { return }
    session.committedPage = true
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    failLoad(in: webView, navigation: navigation)
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    failLoad(in: webView, navigation: navigation)
  }

  private func failLoad(in webView: WKWebView, navigation: WKNavigation?) {
    guard let session = active, session.webView === webView, navigation === session.navigation else { return }
    finish(session, with: .failure(Self.unavailable))
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    guard let session = active, session.webView === webView else { return }
    finish(session, with: .failure(Self.unavailable))
  }

  func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
    guard let session = active, message.webView === session.webView,
          controller === session.webView.configuration.userContentController,
          message.name == Self.channelName, session.committedPage, message.frameInfo.isMainFrame,
          session.webView.url == session.pageURL, message.frameInfo.request.url == session.pageURL else { return }
    let origin = message.frameInfo.securityOrigin
    guard origin.protocol == Self.scheme, origin.host == session.pageURL.host, origin.port == 0 else { return }

    let now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
    guard now < (session.ready ? session.deadline : session.loadDeadline) else {
      return finish(session, with: .failure(Self.unavailable))
    }
    if message.world == .defaultClient {
      if message.body as? String == "interacted" { session.interacted = true }
      return
    }
    guard message.world == .page, let body = message.body as? [String: Any],
          let event = body["event"] as? String else { return }
    switch event {
    case "ready" where body.count == 1 && !session.ready:
      session.ready = true
      scheduleTimeout(for: session, after: session.deadline - now)
    case "unavailable" where body.count == 1:
      finish(session, with: .failure(Self.unavailable))
    case "verified" where body.count == 2 && session.ready && session.interacted:
      guard let value = body["validate"] as? String, Self.isValidProof(value) else {
        return finish(session, with: .failure(Self.unavailable))
      }
      finish(session, with: .success(value))
    default:
      break
    }
  }

  private static func isValidProof(_ value: String) -> Bool {
    !value.isEmpty && value.utf8.count <= 4096 &&
      value == value.trimmingCharacters(in: .whitespacesAndNewlines) &&
      value.rangeOfCharacter(from: .controlCharacters) == nil
  }

  private static let interactionScript = """
    (() => {
      const handler = window.webkit.messageHandlers.neteaseVerification;
      let reported = false;
      for (const eventName of ['pointerdown', 'click', 'keydown']) {
        document.addEventListener(eventName, event => {
          if (reported || !event.isTrusted || !event.target.closest?.('#captcha')) return;
          reported = true;
          handler.postMessage('interacted');
        }, true);
      }
    })();
    """

  static func html(nonce: String) -> String {
    // The public music.163.com captchaId config is used with the SDK's own HTTPS endpoints.
    // The loader uses dynamic Function for its templates.
    let staticHosts = "https://cstaticdun.126.net https://cstaticdun1.126.net https://acstatic-dun.126.net"
    let captchaHosts = "https://c.dun.163.com https://c.dun.163yun.com https://c-v6.dun.163.com"
    let riskHosts = "https://ac.dun.163.com https://ac.dun.163yun.com https://ac-v6.dun.163yun.com"
    let imageHosts = "https://necaptcha.nosdn.127.net https://necaptcha1.nosdn.127.net https://nos.netease.com"
    return #"""
      <!doctype html>
      <html lang="zh-CN">
      <head>
        <meta charset="utf-8">
        <meta name="referrer" content="no-referrer">
        <meta http-equiv="Content-Security-Policy"
          content="default-src 'none'; base-uri 'none'; form-action 'none'; frame-src about:;
          script-src 'nonce-\#(nonce)' 'unsafe-eval' \#(staticHosts) \#(captchaHosts) \#(riskHosts);
          connect-src \#(captchaHosts) \#(riskHosts);
          img-src data: \#(staticHosts) \#(imageHosts) \#(captchaHosts);
          media-src \#(staticHosts) \#(imageHosts) \#(captchaHosts);
          style-src 'unsafe-inline' \#(staticHosts); font-src \#(staticHosts)">
        <style>body{min-height:100vh;margin:0;display:grid;place-items:center}</style>
      </head>
      <body>
        <div id="captcha"></div>
        <script nonce="\#(nonce)">
          (() => {
            const handler = window.webkit.messageHandlers.neteaseVerification;
            const send = (event, value) => handler.postMessage(
              event === 'verified' ? { event, validate: value } : { event }
            );
            const unavailable = () => send('unavailable');
            const loader = document.createElement('script');
            loader.onload = () => {
              try {
                window.initNECaptcha({
                  captchaId: '73a18dc827b24b18ad0783701a75277d',
                  element: '#captcha',
                  mode: 'embed',
                  width: '320px',
                  protocol: 'https',
                  onVerify(error, result) {
                    if (error) return;
                    const value = result?.validate;
                    if (typeof value !== 'string' || !value || value.length > 4096 ||
                        value !== value.trim() || /[\u0000-\u001f\u007f-\u009f]/.test(value)) {
                      unavailable();
                      return;
                    }
                    send('verified', value);
                  },
                  onError: unavailable
                }, () => send('ready'), unavailable);
              } catch {
                unavailable();
              }
            };
            loader.onerror = unavailable;
            loader.src = 'https://cstaticdun.126.net/load.min.js';
            document.head.append(loader);
          })();
        </script>
      </body>
      </html>
      """#
  }

  private final class LocalPage: NSObject, WKURLSchemeHandler {
    private let url: URL
    private let data: Data

    init(url: URL, html: String) {
      self.url = url
      self.data = Data(html.utf8)
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
      guard task.request.url == url, task.request.httpMethod == "GET" else {
        return task.didFailWithError(URLError(.unsupportedURL))
      }
      task.didReceive(URLResponse(
        url: url, mimeType: "text/html", expectedContentLength: data.count, textEncodingName: "utf-8"))
      task.didReceive(data)
      task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
  }
}
