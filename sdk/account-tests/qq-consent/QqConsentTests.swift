import FlutterMacOS
import Foundation
import JavaScriptCore
import WebKit

@main
enum QqConsentTests {
  private static let attempt = String(repeating: "a", count: 32)
  private static let state = String(repeating: "b", count: 32)
  private static let otherAttempt = String(repeating: "c", count: 32)
  private static let otherState = String(repeating: "d", count: 32)
  private static let code = String(repeating: "E", count: 32)
  private static let callback = "https://y.qq.com/portal/wx_redirect.html"
  private static let ui = "FEEDFACE-0000-4123-89AB-001122334455"
  private static let cookieValues: [[String: Any]] = [
    ["name": "p_uin", "value": "offline-uin", "path": "/", "httpOnly": true],
    ["name": "p_skey", "value": "offline-skey", "path": "/oauth2.0", "httpOnly": false],
    ["name": "pt_oauth_token", "value": "offline-token", "path": "/oauth2.0", "httpOnly": true],
  ]
  private static let login = "https://xui.ptlogin2.qq.com/cgi-bin/xlogin?appid=716027609&daid=383&style=33" +
    "&target=self&s_url=https%3A%2F%2Fgraph.qq.com%2Foauth2.0%2Flogin_jump&pt_3rd_aid=100497308&theme=2"

  private static func entry(_ state: String, display: Bool = false) -> String {
    let path = display ? "show?which=Login&display=pc&" : "authorize?"
    return "https://graph.qq.com/oauth2.0/\(path)client_id=100497308&response_type=code&scope=get_user_info&" +
      "state=\(state)&redirect_uri=https%3A%2F%2Fy.qq.com%2Fportal%2Fwx_redirect.html%3Flogin_type%3D1" +
      "%26surl%3Dhttps%253A%252F%252Fy.qq.com%252F"
  }

  private struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
  }

  private static func expect(_ condition: Bool, _ message: String) throws {
    if !condition { throw Failure(message) }
  }

  private static func arguments(
    _ attempt: String = attempt, _ state: String = state,
    cookies: [[String: Any]] = cookieValues, page: String? = nil
  ) -> [String: Any] {
    ["attempt": attempt, "state": state, "cookies": cookies, "page": page ?? entry(state), "ui": ui]
  }

  @MainActor
  static func main() async throws {
    try requestPolicy()
    try callbackPolicy()
    try framePolicy()
    try loginSignal()
    try tlsPolicy()
    try cdnRules()
    try await contentRulesCompile()
    try await cookieStoreIsolation()
    try cancelAndReplay()
    try await cancelDuringSetup()
    try await failureAndTimeout()
    print("PASS: QQ consent inputs, cookies, callbacks, frame and login policy, TLS, WebKit rules, cancellation, replay and timeout")
  }

  private static func requestPolicy() throws {
    guard let request = QqConsentPolicy.Request(arguments()) else { throw Failure("Valid synthetic inputs rejected") }
    let url = URLComponents(url: request.page, resolvingAgainstBaseURL: false)
    let fields = Dictionary(uniqueKeysWithValues: (url?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    try expect(url?.scheme == "https" && url?.host == "graph.qq.com" && url?.path == "/oauth2.0/authorize",
               "Incorrect authorization endpoint")
    try expect(fields == [
      "client_id": "100497308", "response_type": "code", "scope": "get_user_info", "state": state,
      "redirect_uri": "\(callback)?login_type=1&surl=https%3A%2F%2Fy.qq.com%2F",
    ], "Incorrect authorization parameters")
    try expect(request.page.absoluteString.contains("%253A%252F%252Fy.qq.com%252F"),
               "Inner redirect encoding was lost")
    try expect(request.cookies.map(\.name) == ["p_uin", "p_skey", "pt_oauth_token", "ui"],
               "Cookie names changed")
    try expect(request.cookies.map(\.value) == ["offline-uin", "offline-skey", "offline-token", ui],
               "Cookie values changed")
    try expect(request.cookies.map(\.path) == ["/", "/oauth2.0", "/oauth2.0", "/"], "Cookie paths changed")
    try expect(request.cookies.allSatisfy {
      $0.domain == "graph.qq.com" && $0.isSecure && $0.isSessionOnly
        && $0.isHTTPOnly == (["p_uin", "pt_oauth_token"].contains($0.name))
    }, "Cookie authority, lifetime or visibility changed")
    let show = entry(state, display: true)
    try expect(QqConsentPolicy.Request(arguments(page: show))?.page.absoluteString == show,
               "A bound official show location was replaced")
    try expect(QqConsentPolicy.Request(arguments(cookies: []))?.cookies.map(\.name) == ["ui"],
               "Rotated-out cookies prevented the official login page from continuing")
    for bad in [
      arguments(attempt.uppercased()), arguments("bad"), arguments(attempt, state + "0"),
      arguments(attempt, attempt), arguments(cookies: cookieValues + [cookieValues[0]]),
      arguments(cookies: [["name": "other", "value": "offline", "path": "/", "httpOnly": true]]),
      arguments(cookies: [["name": "p_skey", "value": "offline; Domain=qq.com", "path": "/", "httpOnly": false]]),
      arguments(cookies: [["name": "p_skey", "value": "offline\r\nvalue", "path": "/", "httpOnly": false]]),
      arguments(cookies: [["name": "pt_oauth_token", "value": "offline", "path": "/other", "httpOnly": true]]),
      arguments(cookies: [["name": "pt_oauth_token", "value": "offline", "path": "/", "httpOnly": false]]),
      arguments(cookies: [["name": "ui", "value": ui, "path": "/oauth2.0", "httpOnly": false]]),
      arguments(page: entry(otherState)), arguments(page: show + "&state=" + state),
      arguments(page: show.replacingOccurrences(of: "scope=get_user_info", with: "scope=get_user_info%2Cget_app_friends")),
      arguments(page: show.replacingOccurrences(of: "graph.qq.com", with: "graph.qq.com.invalid")),
      arguments(page: show.replacingOccurrences(of: "surl%3Dhttps%253A%252F%252Fy.qq.com%252F", with: "surl%3Dhttps%253A%252F%252Felsewhere.invalid%252F")),
    ] {
      try expect(QqConsentPolicy.Request(bad) == nil, "An invalid input was accepted")
    }
  }

  @MainActor
  private static func cookieStoreIsolation() async throws {
    guard let request = QqConsentPolicy.Request(arguments()) else { throw Failure("Invalid synthetic cookies") }
    let store = WKWebsiteDataStore.nonPersistent()
    let isolated = WKWebsiteDataStore.nonPersistent()
    for cookie in request.cookies { await store.httpCookieStore.setCookie(cookie) }
    let installed = await store.httpCookieStore.allCookies()
    try expect(installed.count == request.cookies.count && request.cookies.allSatisfy { expected in
      installed.contains {
        $0.name == expected.name && $0.value == expected.value && $0.domain == expected.domain &&
          $0.path == expected.path && $0.isSecure && $0.isSessionOnly && $0.isHTTPOnly == expected.isHTTPOnly
      }
    }, "The isolated WebKit store changed or dropped the synthetic session")
    let otherCookies = await isolated.httpCookieStore.allCookies()
    try expect(otherCookies.isEmpty, "An unrelated WebKit store received the session")
  }

  private static func callbackPolicy() throws {
    for location in [
      "\(callback)?login_type=1&surl=https%3A%2F%2Fy.qq.com%2F&state=\(state)&code=\(code)",
      "\(callback)?login_type=1#state=\(state)&code=\(code)",
      "\(callback)?state=\(state)&code=\(code)#_",
    ] {
      try expect(destination(location) == .callback(location), "A valid callback was rejected or rewritten")
    }
    for location in [
      "http://y.qq.com/portal/wx_redirect.html", "https://y.qq.com:444/portal/wx_redirect.html",
      "https://y.qq.com:/portal/wx_redirect.html", "https://%79.qq.com/portal/wx_redirect.html",
      "https://y.qq.com.example.invalid/portal/wx_redirect.html",
      "https://y.qq.com@external.invalid/portal/wx_redirect.html",
      "https://@y.qq.com/portal/wx_redirect.html",
      "https://y.qq.com/portal/%77x_redirect.html", "https://y.qq.com/portal/../portal/wx_redirect.html",
      "https://y.qq.com/portal/wx_redirect.html/", "https://graph.qq.com.evil.invalid/oauth2.0/show",
      "https://ssl.ptlogin2.graph.qq.com/oauth2.0/show", "http://graph.qq.com/oauth2.0/show",
      "https://graph.qq.com:8443/oauth2.0/show", "qq://fallback", "file:///tmp/example",
    ] {
      try expect(destination("\(location)?state=\(state)&code=\(code)") == .rejected(.navigationBlocked),
                 "An external or disguised navigation was accepted")
    }
    for result in [
      "state=\(otherState)&code=\(code)", "code=\(code)", "state=\(state)",
      "state=\(state)&code=short", "state=\(state)&code=\(code)&error=access_denied",
      "state=\(state)&%73tate=\(state)&code=\(code)", "state=\(state)&code=\(code)&%63ode=\(code)",
      "state=\(state)#code=\(code)", "state=\(state)&code=\(code)#error=access_denied",
      "state=\(state)&code=\(code)&surl=https://external.invalid/",
      "state=\(state)&code=\(code)&login_type=2", "state=\(state)&code=\(code)&error_description=error",
    ] {
      try expect(destination("\(callback)?\(result)") == .rejected(.invalidCallback),
                 "An invalid or cross-attempt callback was accepted")
    }
    try expect(destination("\(callback)?state=\(state)&error=access_denied&error_description=offline") ==
               .rejected(.authorizationDenied), "A QQ refusal lost its failure code")
    try expect(destination("\(callback)?state=\(state)&error=login_required") ==
               .rejected(.reauthenticationRequired), "An explicit login requirement was not reported")
    try expect(destination("https://graph.qq.com:443/oauth2.0/authorize") == .allow,
               "Same-origin authorization form was blocked")
  }

  private static func destination(_ location: String) -> QqConsentPolicy.Destination {
    QqConsentPolicy.destination(URL(string: location)!, state: state)
  }

  private static func framePolicy() throws {
    let location = "\(callback)?state=\(state)&code=\(code)"
    let url = URL(string: location)!
    try expect(QqConsentPolicy.navigation(url, state: state, sourceIsMain: true, targetIsMain: true, isDownload: false)
               == .callback(location), "A top-level callback was rejected")
    try expect(QqConsentPolicy.navigation(url, state: state, sourceIsMain: true, targetIsMain: false, isDownload: false)
               == .ignore, "A subframe callback was evaluated")
    for (source, target, download): (Bool, Bool?, Bool) in [(true, nil, false), (false, true, false), (true, true, true)] {
      try expect(QqConsentPolicy.navigation(url, state: state, sourceIsMain: source, targetIsMain: target,
                                            isDownload: download) == .rejected(.navigationBlocked),
                 "A popup, subframe escape or download was accepted")
    }
    let login = URL(string: login)!
    let show = URL(string: entry(state, display: true))!
    let signature = URL(string: "https://ssl.ptlogin2.graph.qq.com/check_sig?ptsigx=synthetic")!
    let jump = URL(string: "https://graph.qq.com/oauth2.0/login_jump")!
    for (destination, source, sourceIsMain, targetIsMain, download, enabled, expected):
      (URL, URL, Bool, Bool?, Bool, Bool, QqConsentPolicy.Destination) in [
        (login, show, true, false, false, false, .ignore),
        (login, show, true, false, false, true, .allow),
        (signature, login, false, false, false, true, .allow),
        (jump, signature, false, false, false, true, .allow),
        (jump, login, false, false, false, true, .allow),
        (jump, login, false, false, false, false, .ignore),
        (signature, show, true, false, false, true, .ignore),
        (login, URL(string: entry(otherState, display: true))!, true, false, false, true, .ignore),
        (URL(string: login.absoluteString + "&s_url=https://elsewhere.invalid")!, show, true, false, false, true, .ignore),
        (URL(string: login.absoluteString.replacingOccurrences(of: "style=33", with: "style=30"))!,
         show, true, false, false, true, .ignore),
        (login, show, true, nil, false, true, .rejected(.navigationBlocked)),
        (login, show, true, true, false, true, .rejected(.navigationBlocked)),
        (login, show, true, false, true, true, .ignore),
        (url, login, false, false, false, true, .ignore),
        (url, login, false, true, false, true, .rejected(.navigationBlocked)),
        (url, show, true, true, false, true, .callback(location)),
      ] {
      try expect(QqConsentPolicy.navigation(destination, state: state, sourceIsMain: sourceIsMain,
                                            targetIsMain: targetIsMain, isDownload: download,
                                            sourceURL: source, loginEnabled: enabled) == expected,
                 "Unexpected policy for the official login frame route")
    }
  }

  private static func loginSignal() throws {
    let origin = "https://graph.qq.com"
    let path = "/oauth2.0/show"
    for (host, route, top, pageState, expected) in [
      (origin, path, "window", "Q = { isNeedLogin: true }", true),
      (origin, path, "window", "Q = { isNeedLogin: false }", false),
      (origin, path, "window", "Q = { isNeedLogin: 'true' }", false),
      (origin, path, "window", "", false),
      (origin, path, "{}", "Q = { isNeedLogin: true }", false),
      (origin, "/other", "window", "Q = { isNeedLogin: true }", false),
      ("https://imgcache.qq.com", path, "window", "Q = { isNeedLogin: true }", false),
    ] {
      guard let context = JSContext() else { throw Failure("JavaScriptCore is unavailable") }
      context.evaluateScript("""
        var window = {};
        window.top = \(top);
        var location = { origin: '\(host)', pathname: '\(route)' };
        \(pageState);
        """)
      let result = context.evaluateScript(QqConsentPolicy.requiresLoginScript)
      try expect(result?.isBoolean == true && result?.toBool() == expected,
                 "The consent page login signal was missing or too broad")
    }
  }

  private static func tlsPolicy() throws {
    let tls = NSURLAuthenticationMethodServerTrust
    for (host, scheme, port, method, active, expected) in [
      ("graph.qq.com", "https", 443, tls, true, URLSession.AuthChallengeDisposition.performDefaultHandling),
      ("IMGCache.QQ.com", "https", 443, tls, true, .performDefaultHandling),
      ("graph.qq.com", "http", 443, tls, true, .cancelAuthenticationChallenge),
      ("imgcache.qq.com", "https", 444, tls, true, .cancelAuthenticationChallenge),
      ("imgcache.qq.com", "https", 443, tls, false, .cancelAuthenticationChallenge),
      ("imgcache.qq.com.", "https", 443, tls, true, .cancelAuthenticationChallenge),
      ("imgcache.qq.com.example.invalid", "https", 443, tls, true, .cancelAuthenticationChallenge),
      ("xui.ptlogin2.qq.com", "https", 443, tls, true, .cancelAuthenticationChallenge),
      ("y.qq.com", "https", 443, tls, true, .cancelAuthenticationChallenge),
      ("graph.qq.com", "https", 443, NSURLAuthenticationMethodHTTPBasic, true, .cancelAuthenticationChallenge),
      ("imgcache.qq.com", "https", 443, NSURLAuthenticationMethodClientCertificate, true, .cancelAuthenticationChallenge),
    ] {
      let space = URLProtectionSpace(host: host, port: port, protocol: scheme, realm: nil, authenticationMethod: method)
      try expect(QqConsentPolicy.authenticationDisposition(for: space, isCurrentBrowser: active) == expected,
                 "Unexpected authentication challenge disposition for \(scheme)://\(host):\(port) (\(method))")
    }
    for host in ["xui.ptlogin2.qq.com", "ssl.ptlogin2.graph.qq.com", "qq-web.cdn-go.cn"] {
      let space = URLProtectionSpace(host: host, port: 443, protocol: "https", realm: nil, authenticationMethod: tls)
      try expect(QqConsentPolicy.authenticationDisposition(for: space, isCurrentBrowser: true, loginEnabled: true)
                 == .performDefaultHandling, "An official login host could not use system TLS validation")
      try expect(QqConsentPolicy.authenticationDisposition(for: space, isCurrentBrowser: true)
                 == .cancelAuthenticationChallenge, "A login host was trusted before the user continued")
    }
    let proxy = URLProtectionSpace(proxyHost: "graph.qq.com", port: 443, type: NSURLProtectionSpaceHTTPSProxy,
                                   realm: nil, authenticationMethod: tls)
    try expect(QqConsentPolicy.authenticationDisposition(for: proxy, isCurrentBrowser: true) == .cancelAuthenticationChallenge,
               "A proxy challenge received default handling")
  }

  private static func cdnRules() throws {
    let cdn = "https://imgcache.qq.com"
    let asset = "\(cdn)/open/connect/widget/pc/login"
    let page = "https://graph.qq.com/oauth2.0/show"
    let css = "\(asset)/qlogin_v2.min.css?max_age=2592000&v=20210112"
    let script = "\(cdn)/c/=/open/connect/widget/pc/login/pt_adapt.js,qlogin_v2.js?v=20181229"
    let image = "\(asset)/img/checkbox-checked.png"
    let sprite = "\(asset)/sprite/sprite.png?max_age=2592000&v=20140108"
    let vip = "\(asset)/sprite/vip_logo.gif?max_age=2592000&v=20140108"
    let loginScript = "https://qq-web.cdn-go.cn/monorepo/526f1ebd/ptlogin/js/c_login_2.js"
    func rules(for loginEnabled: Bool) throws -> [[String: Any]] {
      let data = Data(QqConsentPolicy.contentRules(loginEnabled: loginEnabled).utf8)
      guard let parsed = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
        throw Failure("Invalid resource rules")
      }
      return parsed
    }
    let regularRules = try rules(for: false)
    let loginRules = try rules(for: true)
    let assets = [
      (css, "style-sheet", page, ["ignore-previous-rules", "block-cookies"]),
      (script, "script", page, ["ignore-previous-rules", "block-cookies"]),
      (image, "image", page, ["ignore-previous-rules", "block-cookies"]),
      (sprite, "image", page, ["ignore-previous-rules", "block-cookies"]),
      (vip, "image", page, ["ignore-previous-rules", "block-cookies"]),
      ("\(cdn)/qzone/openapi/favicon.ico?t=20130219", "image", page, ["ignore-previous-rules", "block-cookies"]),
      (vip + "&extra=synthetic", "image", page, ["block", "block-cookies"]),
      (sprite, "document", page, ["block", "block-cookies"]),
      (sprite, "image", "https://graph.qq.com.example.invalid/", ["block", "block-cookies"]),
      (script, "document", page, ["block", "block-cookies"]),
      (script, "script", "https://elsewhere.invalid/", ["block", "block-cookies"]),
      (css + "&token=synthetic", "style-sheet", page, ["block", "block-cookies"]),
      (image + "/other", "image", page, ["block", "block-cookies"]),
      ("https://xui.ptlogin2.qq.com/cgi-bin/xlogin", "document", page, ["block"]),
      ("https://qq-web.cdn-go.cn/monorepo/latest/ptlogin/v4/style/theme/theme_1.css", "style-sheet", page, ["block"]),
      (css.replacingOccurrences(of: "https://", with: "http://"), "style-sheet", page, ["block"]),
      (script.replacingOccurrences(of: "imgcache.qq.com", with: "imgcache.qq.com.example.invalid"), "script", page, ["block"]),
      (login, "document", page, ["block"]),
      (loginScript, "script", page, ["block"]),
    ]
    let loginAssets = [
      (login, "document", page, ["ignore-previous-rules"]),
      ("https://ssl.ptlogin2.graph.qq.com/check_sig?ptsigx=synthetic", "document", page, ["ignore-previous-rules"]),
      ("https://xui.ptlogin2.qq.com/ssl/ptqrshow?appid=716027609", "image", page, ["ignore-previous-rules"]),
      ("https://xui.ptlogin2.qq.com/ssl/ptqrlogin?aid=716027609", "script", page, ["ignore-previous-rules"]),
      (loginScript, "script", page, ["ignore-previous-rules", "block-cookies"]),
      ("\(cdn)/ptlogin/v4/style/40/images/logo.png", "image", page, ["ignore-previous-rules", "block-cookies"]),
      (loginScript, "document", page, ["block", "block-cookies"]),
      (loginScript + "?wrong=1", "script", page, ["block", "block-cookies"]),
      (loginScript, "script", "https://graph.qq.com/elsewhere", ["block", "block-cookies"]),
      ("https://xui.ptlogin2.qq.com/ssl/unlisted?appid=716027609", "script", page, ["block"]),
      ("https://xui.ptlogin2.qq.com.invalid/cgi-bin/xlogin?appid=716027609", "document", page, ["block"]),
      ("https://captcha.gtimg.com/1/tcaptcha-frame", "document", page, ["block"]),
    ]
    for (rules, cases) in [(regularRules, assets), (loginRules, loginAssets)] {
      for (location, type, top, expected) in cases {
        var actions = [String]()
        for rule in rules {
          guard let trigger = rule["trigger"] as? [String: Any],
                let pattern = trigger["url-filter"] as? String,
                let action = (rule["action"] as? [String: String])?["type"] else { throw Failure("Invalid resource rule") }
          let options: String.CompareOptions = trigger["url-filter-is-case-sensitive"] as? Bool == true
            ? .regularExpression : [.regularExpression, .caseInsensitive]
          let types = trigger["resource-type"] as? [String]
          let tops = trigger["if-top-url"] as? [String]
          guard location.range(of: pattern, options: options) != nil,
                types?.contains(type) ?? true,
                tops?.contains(where: { top.range(of: $0, options: .regularExpression) != nil }) ?? true else { continue }
          if action == "ignore-previous-rules" { actions.removeAll() }
          actions.append(action)
        }
        try expect(actions == expected, "A CDN request escaped its resource or cookie policy")
      }
    }
  }

  @MainActor
  private static func contentRulesCompile() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    guard let store = WKContentRuleListStore(url: directory) else { throw Failure("Rule compiler not available") }
    for enabled in [false, true] {
      let rules = try await store.compileContentRuleList(
        forIdentifier: "offline-consent-\(enabled)",
        encodedContentRuleList: QqConsentPolicy.contentRules(loginEnabled: enabled)
      )
      try expect(rules != nil, "WebKit did not compile the consent content rules")
    }
  }

  @MainActor
  private static func cancelAndReplay() throws {
    let consent = QqConsent(loadRules: { throw Failure("A synchronously cancelled attempt should never prepare") })
    var replies = [Any?]()
    var cancelReplies = [Any?]()
    let authorize = FlutterMethodCall(methodName: "authorize", arguments: arguments())
    let second = FlutterMethodCall(methodName: "authorize", arguments: arguments(otherAttempt, otherState))
    consent.handle(authorize) { replies.append($0) }
    consent.handle(second) { replies.append($0) }
    try expect(replies.count == 1 && (replies[0] as? FlutterError)?.code == "busy", "Concurrent attempt was accepted")
    consent.handle(FlutterMethodCall(methodName: "cancel", arguments: ["attempt": otherAttempt])) {
      cancelReplies.append($0)
    }
    try expect(replies.count == 1, "A cancel from another attempt ended the active attempt")
    let cancel = FlutterMethodCall(methodName: "cancel", arguments: ["attempt": attempt])
    consent.handle(cancel) { cancelReplies.append($0) }
    consent.handle(cancel) { cancelReplies.append($0) }
    try expect(replies.count == 2 && replies[1] == nil, "Matching cancel did not complete exactly once")
    try expect(cancelReplies.count == 3 && cancelReplies.allSatisfy { $0 == nil }, "Cancel acknowledgments changed")
    consent.handle(authorize) { replies.append($0) }
    let reusedState = FlutterMethodCall(methodName: "authorize", arguments: arguments(otherAttempt, state))
    consent.handle(reusedState) { replies.append($0) }
    try expect(replies.count == 4 && replies[2...3].allSatisfy { ($0 as? FlutterError)?.code == "invalid_arguments" },
               "An ended attempt or its state could be replayed")
    consent.handle(second) { replies.append($0) }
    consent.handle(FlutterMethodCall(methodName: "cancel", arguments: ["attempt": otherAttempt])) { _ in }
    try expect(replies.count == 5 && replies[4] == nil, "A fresh attempt could not start after cancellation")
  }

  @MainActor
  private static func cancelDuringSetup() async throws {
    var starting: CheckedContinuation<Void, Never>?
    var setup: CheckedContinuation<WKContentRuleList, Error>?
    let consent = QqConsent(loadRules: {
      guard let starting else { throw Failure("Fresh attempt failed to load its rules") }
      return try await withCheckedThrowingContinuation { continuation in
        setup = continuation
        starting.resume()
      }
    })
    var replies = [Any?]()
    await withCheckedContinuation { continuation in
      starting = continuation
      consent.handle(FlutterMethodCall(methodName: "authorize", arguments: arguments())) { replies.append($0) }
    }
    starting = nil
    consent.handle(FlutterMethodCall(methodName: "cancel", arguments: ["attempt": attempt])) { _ in }
    setup?.resume(throwing: Failure("Cancelled attempt failed late"))

    let freshResult: FlutterError? = await withCheckedContinuation { continuation in
      let fresh = FlutterMethodCall(methodName: "authorize", arguments: arguments(otherAttempt, otherState))
      consent.handle(fresh) { continuation.resume(returning: $0 as? FlutterError) }
    }
    try expect(replies.count == 1 && replies[0] == nil && freshResult?.code == "load_failed",
               "Late setup completed a cancelled attempt again or interfered with a fresh attempt")
  }

  @MainActor
  private static func failureAndTimeout() async throws {
    let authorize = FlutterMethodCall(methodName: "authorize", arguments: arguments())
    let failed = QqConsent(loadRules: { throw Failure("Synthetic rule error with a private detail") })
    let timedOut = QqConsent(timeoutNanoseconds: 1_000_000, loadRules: {
      try await Task.sleep(nanoseconds: 1_000_000_000)
      throw Failure("Late rule failure")
    })
    for (consent, failure) in [(failed, QqConsentFailure.loadFailed), (timedOut, .timeout)] {
      let result: FlutterError? = await withCheckedContinuation { continuation in
        consent.handle(authorize) { continuation.resume(returning: $0 as? FlutterError) }
      }
      try expect(result?.code == failure.rawValue && result?.message == failure.flutterError.message && result?.details == nil,
                 "Rule or timeout failure exposed details or had the wrong error code")
    }
  }
}
