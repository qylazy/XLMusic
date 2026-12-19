import Foundation
import WebKit

@main
@MainActor
enum NeteaseVerificationTests {
  private struct CheckFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
  }

  private static let first = NeteaseVerification.Attempt([
    "provider": "netease", "attempt": "0123456789abcdef0123456789abcdef",
  ])!
  private static let second = NeteaseVerification.Attempt([
    "provider": "netease", "attempt": "fedcba9876543210fedcba9876543210",
  ])!
  private static let simulatedInput = "window.webkit.messageHandlers.neteaseVerification.postMessage('interacted');"
  private static let fakeSDK = """
    window.initNECaptcha = (options, ready, unavailable) => {
      if (options.mode !== 'embed' || options.protocol !== 'https' ||
          document.querySelector(options.element)?.id !== 'captcha') {
        unavailable();
        return;
      }
      window.sdkOptions = options;
      ready();
    };
    """

  private static func expect(_ condition: Bool, _ message: String) throws {
    if !condition { throw CheckFailure(message) }
  }

  private static func unavailable(_ operation: () async throws -> String?) async throws {
    do {
      _ = try await operation()
      throw CheckFailure("Expected verification_unavailable")
    } catch let error as AccountFailure {
      try expect(error.code == "verification_unavailable", "Unexpected verification error code")
    }
  }

  static func main() async throws {
    try argumentsAndQQHost()
    try await sourceAndCancellation()
    try await payloads()
    try await loadingTimeout()
    print("PASS: NetEase verification protocol, offline SDK callbacks, navigation, lifetime and QQ host policy")
  }

  private static func argumentsAndQQHost() throws {
    let valid = "0123456789abcdef0123456789abcdef"
    for arguments: [String: Any] in [
      [:], ["provider": "qq", "attempt": valid], ["provider": "netease"], ["provider": "netease", "attempt": 42],
      ["provider": "netease", "attempt": valid.uppercased()], ["provider": "netease", "attempt": valid + "\n"],
      ["provider": "netease", "attempt": String(valid.dropLast()) + "é"],
      ["provider": "netease", "attempt": valid, "url": "https://music.163.com"],
    ] {
      try expect(NeteaseVerification.Attempt(arguments) == nil, "Accepted an invalid method argument")
    }
    try expect(first != second, "Distinct attempts must remain distinct")
    let qq = AccountProvider.qq.website!
    let callback = URL(string: "https://ssl.ptlogin2.graph.qq.com/check_sig")!
    try expect(qq.allows(callback), "QQ's exact callback host must be permitted")
    for raw in [
      "http://ssl.ptlogin2.graph.qq.com/check_sig",
      "https://ssl.ptlogin2.graph.qq.com:444/check_sig",
      "https://ssl.ptlogin2.graph.qq.com.example.invalid/check_sig",
      "https://other.ssl.ptlogin2.graph.qq.com/check_sig",
      "https://ssl.ptlogin2.graph.qq.com@other.invalid/check_sig",
    ] {
      try expect(!qq.allows(URL(string: raw)), "QQ's callback policy accepted a different origin")
    }
  }

  @MainActor
  private final class Fixture {
    var view: WKWebView?
    lazy var verifier = NeteaseVerification(
      pageHTML: { nonce in
        let html = NeteaseVerification.html(nonce: nonce)
        let sdk = Data(fakeSDK.utf8).base64EncodedString()
        let offlinePolicy = """
          <head><meta http-equiv="Content-Security-Policy"
          content="default-src 'none'; script-src 'nonce-\(nonce)' 'unsafe-eval' data:;
          style-src 'unsafe-inline'; frame-src about:">
          """
        guard html.contains("<head>") else { return "" }
        return html
          .replacingOccurrences(of: "<head>", with: offlinePolicy)
          .replacingOccurrences(of: "https://cstaticdun.126.net/load.min.js", with: "data:text/javascript;base64,\(sdk)")
          .replacingOccurrences(of: "script-src ", with: "script-src data: ")
      },
      present: { [weak self] view, _ in
        self?.view = view
        return nil
      },
      loadTimeout: 5, attemptTimeout: 8)

    func start(_ attempt: NeteaseVerification.Attempt) async throws -> (Task<String?, Error>, WKWebView) {
      view = nil
      let reply = Task { try await verifier.verify(attempt) }
      for _ in 0..<100 {
        if let view, !view.isLoading, view.url != nil,
           (try await view.evaluateJavaScript("typeof window.sdkOptions") as? String) == "object" {
          try expect(!view.configuration.websiteDataStore.isPersistent, "Verification uses persistent web data")
          return (reply, view)
        }
        try await Task.sleep(nanoseconds: 30_000_000)
      }
      verifier.cancel(attempt)
      throw CheckFailure("The offline SDK fixture failed to load")
    }
  }

  private static func sourceAndCancellation() async throws {
    let fixture = Fixture()
    let (reply, view) = try await fixture.start(first)
    let url = view.url
    let blockedPopup = try await view.evaluateJavaScript("window.open('about:blank', '_blank') === null")
    try expect(blockedPopup as? Bool == true, "A popup opened from the verification page")
    _ = try await view.evaluateJavaScript("location.href = 'about:blank'; true")
    _ = view.load(URLRequest(url: url!))
    try await Task.sleep(nanoseconds: 100_000_000)
    try expect(view.url == url, "An arbitrary main-frame navigation was allowed")
    let stillLoaded = try await view.evaluateJavaScript("typeof window.sdkOptions")
    try expect(stillLoaded as? String == "object", "A main-frame reload replaced the approved page")

    // Page-world calls and synthetic DOM events cannot supply the isolated user-input signal.
    _ = try await view.evaluateJavaScript("""
      \(simulatedInput)
      document.querySelector('#captcha').dispatchEvent(new PointerEvent('pointerdown', { bubbles: true }));
      window.sdkOptions.onVerify(null, {validate: 'fixture-proof'});
      true;
      """)
    fixture.verifier.cancel(second)
    try await unavailable { try await fixture.verifier.verify(second) }

    // Model the isolated signal so a child frame's callback must still be rejected.
    _ = try await view.callAsyncJavaScript(
      simulatedInput + "return true;", arguments: [:], in: nil, contentWorld: .defaultClient)
    _ = try await view.callAsyncJavaScript("""
      const child = document.createElement('iframe');
      const loaded = new Promise(resolve => child.onload = resolve);
      child.src = 'about:blank';
      document.body.append(child);
      await loaded;
      child.contentWindow.eval("window.webkit.messageHandlers.neteaseVerification.postMessage({event:'verified',validate:'fixture-child'});");
      return true;
      """, arguments: [:], in: nil, contentWorld: .page)
    try await unavailable { try await fixture.verifier.verify(second) }
    fixture.verifier.cancel(first)
    try expect(try await reply.value == nil, "Cancellation must return null")
    try expect(view.navigationDelegate == nil && view.uiDelegate == nil, "Cancellation did not detach the old view")

    let (replacement, replacementView) = try await fixture.start(second)
    try expect(replacementView !== view &&
      replacementView.configuration.websiteDataStore !== view.configuration.websiteDataStore,
      "A new round shared the old verification view or data store")
    _ = try? await view.evaluateJavaScript("window.sdkOptions.onVerify(null, {validate:'fixture-stale'}); true")
    fixture.verifier.cancel(first)
    try await unavailable { try await fixture.verifier.verify(first) }
    fixture.verifier.cancel(second)
    try expect(try await replacement.value == nil, "A stale event affected the replacement")
  }

  private static func payloads() async throws {
    let fixture = Fixture()
    let (reply, view) = try await fixture.start(first)
    _ = try await view.callAsyncJavaScript(
      simulatedInput + "return true;", arguments: [:], in: nil, contentWorld: .defaultClient)
    _ = try await view.evaluateJavaScript("""
      window.sdkOptions.onVerify(new Error('fixture failure'), {validate: 'fixture-rejected'});
      window.sdkOptions.onVerify(null, {validate: 'fixture-accepted'});
      window.sdkOptions.onVerify(null, {validate: 'fixture-duplicate'});
      true;
      """)
    try expect(try await reply.value == "fixture-accepted", "The one successful callback did not reach its caller")

    // Send malformed results directly to exercise the native checks independently of the bootstrap script.
    for expression in ["''", "'  '", "'a\\u0000b'", "'你'.repeat(1366)", "false"] {
      let (invalid, invalidView) = try await fixture.start(first)
      _ = try await invalidView.callAsyncJavaScript(
        simulatedInput + "return true;", arguments: [:], in: nil, contentWorld: .defaultClient)
      _ = try await invalidView.evaluateJavaScript("""
        window.webkit.messageHandlers.neteaseVerification.postMessage({event:'verified',validate:\(expression)});
        true;
        """)
      try await unavailable { try await invalid.value }
    }

    let (failure, failedView) = try await fixture.start(first)
    _ = try await failedView.evaluateJavaScript("window.sdkOptions.onError(new Error('fixture load failure')); true")
    try await unavailable { try await failure.value }
  }

  private static func loadingTimeout() async throws {
    let verifier = NeteaseVerification(
      pageHTML: { _ in "<!doctype html><meta charset='utf-8'>" }, present: { _, _ in nil },
      loadTimeout: 0.15, attemptTimeout: 1)
    try await unavailable { try await verifier.verify(first) }
    try await unavailable { try await verifier.verify(first) }
  }
}
