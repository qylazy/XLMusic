import AppKit
import CryptoKit
import FlutterMacOS
import Foundation
import WebKit

enum QqConsentFailure: String, Error, Equatable {
  case invalidArguments = "invalid_arguments"
  case busy
  case timeout
  case navigationBlocked = "navigation_blocked"
  case reauthenticationRequired = "reauthentication_required"
  case authorizationDenied = "authorization_denied"
  case invalidCallback = "invalid_callback"
  case loadFailed = "load_failed"

  var flutterError: FlutterError {
    let message: String
    switch self {
    case .invalidArguments: message = "QQ 授权参数无效，请重新扫码。"
    case .busy: message = "正在等待本轮 QQ 授权。"
    case .timeout: message = "等待 QQ 授权超时，请重新扫码。"
    case .navigationBlocked: message = "QQ 授权窗口阻止了不受信任的跳转。"
    case .reauthenticationRequired: message = "QQ 要求进一步验证，当前授权窗口无法继续。"
    case .authorizationDenied: message = "QQ 互联未授予登录权限，请在 QQ 官方页面确认授权。"
    case .invalidCallback: message = "QQ 授权回调无效或与本轮扫码不匹配，请重新扫码。"
    case .loadFailed: message = "无法加载 QQ 授权页面，请检查网络后重试。"
    }
    return FlutterError(code: rawValue, message: message, details: nil)
  }
}

enum QqConsentPolicy {
  static let graphHost = "graph.qq.com"
  private static let cdnHost = "imgcache.qq.com"
  private static let graphURL = URL(string: "https://graph.qq.com/")!
  private static let authorizePath = "/oauth2.0/authorize"
  private static let jumpPath = "/oauth2.0/login_jump"
  private static let showPath = "/oauth2.0/show"
  private static let callbackHost = "y.qq.com"
  private static let callbackPath = "/portal/wx_redirect.html"
  private static let loginHost = "xui.ptlogin2.qq.com"
  private static let loginPath = "/cgi-bin/xlogin"
  private static let signatureHost = "ssl.ptlogin2.graph.qq.com"
  private static let loginCDNHost = "qq-web.cdn-go.cn"
  private static let loginAssets = "/monorepo/526f1ebd/ptlogin"
  private static let cookiePaths: Set<String> = ["/", "/oauth2.0", "/oauth2.0/", showPath, jumpPath, authorizePath]
  private static let redirectURI = "https://y.qq.com/portal/wx_redirect.html?login_type=1&surl=https%3A%2F%2Fy.qq.com%2F"
  private static let cookieNames: Set<String> = ["p_uin", "p_skey", "pt_oauth_token"]
  private static let responseFields: Set<String> = ["state", "code", "error", "error_description", "error_uri"]

  static func authenticationDisposition(
    for space: URLProtectionSpace, isCurrentBrowser: Bool, loginEnabled: Bool = false
  ) -> URLSession.AuthChallengeDisposition {
    guard isCurrentBrowser, !space.isProxy(),
          space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
          space.protocol == "https", space.port == 443,
          ([graphHost, cdnHost].contains(space.host.lowercased()) ||
           loginEnabled && [loginHost, signatureHost, loginCDNHost].contains(space.host.lowercased())) else {
      return .cancelAuthenticationChallenge
    }
    return .performDefaultHandling
  }

  // The graph page needs a fixed set of Tencent CDN files. Keep the exceptions
  // scoped to those resource types, the graph document, and observed URLs.
  static func contentRules(loginEnabled: Bool = false) -> String {
    let graph = #"^https://graph[.]qq[.]com(:443)?/oauth2[.]0/"#
    let showDocument = graph + #"show([?].*)?$"#
    let cdn = #"^https://imgcache[.]qq[.]com"#
    let asset = "/open/connect/widget/pc/login"
    let patterns = [
      ("style-sheet", asset + #"/qlogin_v2[.]min[.]css([?]max_age=2592000&v=20210112)?$"#),
      ("script", #"/c/=/open/connect/widget/pc/login/pt_adapt[.]js,qlogin_v2[.]js([?]v=20181229)?$"#),
      ("image", #"/qzone/openapi/favicon[.]ico([?]t=20130219)?$"#),
      ("image", asset + #"/sprite/sprite[.]png([?]max_age=2592000&v=20140108)?$"#),
      ("image", asset + #"/sprite/vip_logo[.]gif([?]max_age=2592000&v=20140108)?$"#),
    ] + [
      "checkbox-checked-disabled", "checkbox-checked", "checkbox-unchecked",
      "logo_question", "logo_question_ie", "qqlogo_2022", "qqlogo_2022_ie",
    ].map { ("image", asset + "/img/" + $0 + #"[.]png$"#) }
    let ignore = ["type": "ignore-previous-rules"]
    var rules: [[String: Any]] = [
      ["trigger": ["url-filter": ".*"], "action": ["type": "block"]],
      // The navigation delegate cancels the callback document before load.
      ["trigger": ["url-filter": #"^https://y[.]qq[.]com(:443)?/portal/wx_redirect[.]html([?#].*)?$"#,
                   "resource-type": ["document"]], "action": ignore],
    ]
    for path in ["authorize", "show", "login_jump"] {
      rules.append(["trigger": ["url-filter": graph + path + #"([?].*)?$"#,
                                "resource-type": ["document"]], "action": ignore])
    }
    for (type, path) in patterns {
      rules.append(["trigger": ["url-filter": cdn + path, "url-filter-is-case-sensitive": true,
                                "if-top-url": [showDocument], "resource-type": [type]], "action": ignore])
    }
    if loginEnabled {
      let login = #"^https://xui[.]ptlogin2[.]qq[.]com(:443)?"#
      let signature = #"^https://ssl[.]ptlogin2[.]graph[.]qq[.]com(:443)?"#
      let loginCDN = #"^https://qq-web[.]cdn-go[.]cn"#
      let loginPatterns = [
        ("document", login + #"/cgi-bin/xlogin[?].+$"#),
        ("document", signature + #"/check_sig[?].+$"#),
        ("image", login + #"/ssl/ptqrshow[?].+$"#),
        ("script", login + #"/ssl/ptqrlogin[?].+$"#),
        ("script", login + #"/js/c_login_2[.]js[?]v=526f1ebd$"#),
        ("script", loginCDN + loginAssets + #"/js/c_login_2[.]js$"#),
        ("style-sheet", loginCDN + loginAssets + #"/v4/style/theme/theme_2[.]css$"#),
        ("image", loginCDN + loginAssets + #"/v4/style/20/images/shouQ_v2/qr_tips[.]png$"#),
      ] + ["icon_3_8", "icon_3_tiny", "logo", "onekey_tips"].map {
        ("image", cdn + "/ptlogin/v4/style/40/images/" + $0 + #"[.]png$"#)
      } + [
        "checkbox_checked", "checkbox_checked_ie", "checkbox_unchecked", "error_icon", "go_left",
        "go_right", "phone", "vip", "vip_ie",
      ].map {
        ("image", loginCDN + loginAssets + "/v4/style/40/images/" + $0 + #"[.]png$"#)
      }
      for (type, url) in loginPatterns {
        rules.append(["trigger": ["url-filter": url, "url-filter-is-case-sensitive": true,
                                  "if-top-url": [showDocument], "resource-type": [type]], "action": ignore])
      }
      rules.append(["trigger": ["url-filter": loginCDN + "/"], "action": ["type": "block-cookies"]])
    }
    rules.append(["trigger": ["url-filter": cdn + "/"], "action": ["type": "block-cookies"]])
    // All values are static JSON primitives.
    return String(decoding: try! JSONSerialization.data(withJSONObject: rules), as: UTF8.self)
  }

  struct Request {
    let attempt: String
    let state: String
    let cookies: [HTTPCookie]
    let page: URL

    init?(_ arguments: Any?) {
      guard let arguments = arguments as? [String: Any],
            Set(arguments.keys) == ["attempt", "state", "page", "ui", "cookies"],
            let attempt = QqConsentPolicy.attempt(in: arguments),
            let state = arguments["state"] as? String,
            QqConsentPolicy.isNonce(state), attempt != state,
            let values = arguments["cookies"] as? [[String: Any]],
            let ui = arguments["ui"] as? String, isUIIdentifier(ui),
            let cookies = QqConsentPolicy.graphCookies(values, ui: ui),
            let target = arguments["page"] as? String, target.utf8.count <= 4096,
            let page = URL(string: target), page.absoluteString == target,
            QqConsentPolicy.isEntryPage(page, state: state) else { return nil }
      self.attempt = attempt
      self.state = state
      self.cookies = cookies
      self.page = page
    }
  }

  static func attempt(in arguments: [String: Any]) -> String? {
    guard let attempt = arguments["attempt"] as? String, isNonce(attempt) else { return nil }
    return attempt
  }

  private static func isNonce(_ value: String) -> Bool {
    value.utf8.count == 32 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
  }

  private static func isUIIdentifier(_ value: String) -> Bool {
    value.range(of: #"^[0-9A-F]{8}-[0-9A-F]{4}-4[0-9A-F]{3}-[89AB][0-9A-F]{3}-[0-9A-F]{12}$"#,
                options: .regularExpression) != nil && value.utf8.count == 36
  }

  private static func graphCookies(_ values: [[String: Any]], ui: String) -> [HTTPCookie]? {
    guard values.count <= cookieNames.count * cookiePaths.count else { return nil }
    var cookies = [HTTPCookie]()
    var seen = Set<String>()
    for record in values + [["name": "ui", "value": ui, "path": "/", "httpOnly": false]] {
      guard Set(record.keys) == ["name", "value", "path", "httpOnly"],
            let name = record["name"] as? String, cookieNames.contains(name) || name == "ui",
            let path = record["path"] as? String, cookiePaths.contains(path),
            let value = record["value"] as? String,
            let httpOnly = record["httpOnly"] as? Bool,
            name == "ui" || name == "p_skey" || httpOnly,
            seen.insert("\(name):\(path)").inserted,
            (1...2048).contains(value.utf8.count),
            value.utf8.allSatisfy({
              (33...126).contains($0) && ![34, 44, 59, 92].contains($0)
            }) else { return nil }
      // The UI identifier is generated by Dart. The channel cannot supply any
      // other cookie named ui, even at another path.
      if name == "ui", path != "/" || value != ui || httpOnly { return nil }
      var properties: [HTTPCookiePropertyKey: Any] = [
        .originURL: graphURL, .name: name, .value: value, .path: path,
        .secure: "TRUE", .discard: "TRUE",
      ]
      if httpOnly { properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
      guard let cookie = HTTPCookie(properties: properties),
            cookie.domain == graphHost, cookie.path == path, cookie.isSecure, cookie.isSessionOnly,
            cookie.isHTTPOnly == httpOnly else { return nil }
      cookies.append(cookie)
    }
    return cookies
  }

  private static func isEntryPage(_ url: URL, state: String) -> Bool {
    guard let authority = httpsAuthority(url), authority == graphHost || authority == "\(graphHost):443",
          let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
          [authorizePath, showPath].contains(components.percentEncodedPath),
          components.fragment == nil, let query = components.percentEncodedQuery,
          let values = fields(query),
          values["state"] == state, values["client_id"] == "100497308",
          values["response_type"] == "code", values["scope"] == "get_user_info",
          let redirect = values["redirect_uri"], isReturnURI(redirect) else { return false }
    for (key, value) in values {
      switch key {
      case "state", "client_id", "response_type", "scope", "redirect_uri": continue
      case "which" where ["login", "authorize", "auth"].contains(value.lowercased()): continue
      case "display" where value == "pc": continue
      case "from_ptlogin", "src", "update_auth": if value == "1" { continue }
      case "openapi" where value == "1010": continue
      case "switch" where value.isEmpty: continue
      default: break
      }
      return false
    }
    return true
  }

  private static func isReturnURI(_ value: String) -> Bool {
    if value == redirectURI { return true }
    guard let url = URL(string: value), let authority = httpsAuthority(url),
          [callbackHost, "\(callbackHost):443"].contains(authority),
          let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
          components.percentEncodedPath == callbackPath, components.fragment == nil,
          let values = fields(components.percentEncodedQuery ?? ""), values.count == 2,
          values["login_type"] == "1", let site = values["surl"] else { return false }
    return isReturnSite(site)
  }

  enum Destination: Equatable {
    case ignore
    case allow
    case callback(String)
    case rejected(QqConsentFailure)
  }

  static func navigation(
    _ url: URL?, state: String, sourceIsMain: Bool, targetIsMain: Bool?, isDownload: Bool,
    sourceURL: URL? = nil, loginEnabled: Bool = false
  ) -> Destination {
    if targetIsMain == false {
      guard loginEnabled, !isDownload, let url, let sourceURL else { return .ignore }
      if sourceIsMain && isEntryPage(sourceURL, state: state) && isLoginPage(url) {
        return .allow
      }
      if !sourceIsMain && isLoginFrameURL(sourceURL) && isLoginFrameURL(url) {
        return .allow
      }
      return .ignore
    }
    guard targetIsMain == true, sourceIsMain, !isDownload, let url else {
      return .rejected(.navigationBlocked)
    }
    return destination(url, state: state)
  }

  static func isLoginFrameURL(_ url: URL) -> Bool {
    if isLoginPage(url) { return true }
    guard let authority = httpsAuthority(url),
          let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
          components.fragment == nil else { return false }
    let path = components.percentEncodedPath
    if [signatureHost, "\(signatureHost):443"].contains(authority) {
      return path == "/check_sig" && components.percentEncodedQuery?.isEmpty == false
    }
    return [graphHost, "\(graphHost):443"].contains(authority) && path == jumpPath
  }

  static func isConsentPage(_ url: URL) -> Bool {
    guard let authority = httpsAuthority(url), authority == graphHost || authority == "\(graphHost):443" else {
      return false
    }
    return URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath == showPath
  }

  // The official show page sets this flag before requesting its login frame.
  // Read only the Boolean in the main document, with no access to form fields or cookies.
  static let requiresLoginScript = """
    window === window.top && location.origin === 'https://\(graphHost)' &&
      location.pathname === '\(showPath)' && globalThis.Q?.isNeedLogin === true
    """

  private static func isLoginPage(_ url: URL) -> Bool {
    guard let authority = httpsAuthority(url), authority == loginHost || authority == "\(loginHost):443" else {
      return false
    }
    guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
          components.percentEncodedPath == loginPath, components.fragment == nil,
          let values = fields(components.percentEncodedQuery ?? ""),
          values["appid"] == "716027609", values["daid"] == "383", values["style"] == "33",
          values["s_url"] == "https://graph.qq.com/oauth2.0/login_jump",
          values["pt_3rd_aid"] == "100497308", values["target"] == "self" else { return false }
    return Set(values.keys).isSubset(of: [
      "appid", "daid", "style", "s_url", "pt_3rd_aid", "target", "login_text", "hide_title_bar",
      "hide_border", "pt_feedback_link", "theme", "verify_theme", "pt_disable_pwd",
    ])
  }

  private static func httpsAuthority(_ url: URL) -> String? {
    let location = url.absoluteString
    guard location.prefix(8).lowercased() == "https://" else { return nil }
    return location.dropFirst(8).prefix(while: { !"/?#".contains($0) }).lowercased()
  }

  static func destination(_ url: URL, state: String) -> Destination {
    guard let authority = httpsAuthority(url) else { return .rejected(.navigationBlocked) }
    switch authority {
    case graphHost, "\(graphHost):443":
      guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            components.fragment == nil,
            isEntryPage(url, state: state) ||
              components.percentEncodedPath == authorizePath && components.percentEncodedQuery == nil else {
        return .rejected(.navigationBlocked)
      }
      return .allow
    case callbackHost, "\(callbackHost):443":
      guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            components.percentEncodedPath == callbackPath else { return .rejected(.navigationBlocked) }
      return callback(components, location: url.absoluteString, state: state)
    default:
      return .rejected(.navigationBlocked)
    }
  }

  private static func callback(_ components: URLComponents, location: String, state: String) -> Destination {
    let fragment = components.percentEncodedFragment ?? ""
    let fragmentFields = ["_", "_=_", "/"].contains(fragment) ? "" : fragment
    guard location.utf8.count <= 8192,
          let query = fields(components.percentEncodedQuery ?? ""),
          let fragment = fields(fragmentFields, isFragment: true),
          Set(query.keys).isDisjoint(with: fragment.keys) else { return .rejected(.invalidCallback) }

    let resultInFragment = !responseFields.isDisjoint(with: fragment.keys)
    guard !resultInFragment || responseFields.isDisjoint(with: query.keys) else { return .rejected(.invalidCallback) }
    let result = resultInFragment ? fragment : query
    guard result["state"] == state else { return .rejected(.invalidCallback) }
    if let error = result["error"], !error.isEmpty, result["code"] == nil {
      return .rejected(error == "login_required" ? .reauthenticationRequired : .authorizationDenied)
    }
    let loginType = query["login_type"] ?? fragment["login_type"]
    let returnSite = query["surl"] ?? fragment["surl"]
    guard result["error"] == nil, result["error_description"] == nil, result["error_uri"] == nil,
          let code = result["code"], isNonce(code.lowercased()),
          loginType == nil || loginType == "1",
          returnSite.map(isReturnSite) ?? true else { return .rejected(.invalidCallback) }
    // Dart remains the authority for final callback validation and code exchange.
    return .callback(location)
  }

  private static func isReturnSite(_ value: String) -> Bool {
    ["https://y.qq.com/", "https://y.qq.com", "https://y.qq.com:443/", "https://y.qq.com:443",
     "https%3a%2f%2fy.qq.com%2f"].contains(value.lowercased())
  }

  private static func fields(_ raw: String, isFragment: Bool = false) -> [String: String]? {
    var fields = [String: String]()
    for field in raw.split(separator: "&") {
      let parts = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
      guard !isFragment || parts.count == 2,
            let key = parts.first.flatMap({ decodeField($0) }), !key.isEmpty,
            !isFragment || !key.hasPrefix("/"),
            fields[key] == nil,
            let value = parts.count == 2 ? decodeField(parts[1]) : "" else { return nil }
      fields[key] = value
    }
    return fields
  }

  private static func decodeField(_ part: Substring) -> String? {
    part.replacingOccurrences(of: "+", with: " ").removingPercentEncoding
  }
}

@MainActor
final class QqConsent: NSObject, WKNavigationDelegate, WKUIDelegate {
  private struct Browser {
    let webView: WKWebView
    let panel: AccountPanel
  }

  private struct Pending {
    let id: UUID
    let attempt: String
    let state: String
    let reply: FlutterResult
    let timeout: Task<Void, Never>
    var setup: Task<Void, Never>?
    var browser: Browser?
    var navigation: WKNavigation?
    var loginAlert: NSAlert?
    var loginEnabled = false
  }

  private let timeoutNanoseconds: UInt64
  private let loadRules: @MainActor () async throws -> WKContentRuleList
  private var pending: Pending?
  private var usedNonces = Set<SHA256.Digest>()

  init(
    timeoutNanoseconds: UInt64 = 90_000_000_000,
    loadRules: (@MainActor () async throws -> WKContentRuleList)? = nil
  ) {
    self.timeoutNanoseconds = timeoutNanoseconds
    self.loadRules = loadRules ?? {
      guard let rules = try await WKContentRuleListStore.default().compileContentRuleList(
        forIdentifier: "xlmusic-qq-consent-v4", encodedContentRuleList: QqConsentPolicy.contentRules()
      ) else { throw QqConsentFailure.loadFailed }
      return rules
    }
  }

  static func register(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.xinglanzhenke.xlmusic/qq-consent", binaryMessenger: messenger)
    let consent = QqConsent()
    channel.setMethodCallHandler { call, reply in
      // Flutter's macOS platform channel invokes the handler on the main thread.
      MainActor.assumeIsolated { consent.handle(call, reply: reply) }
    }
  }

  func handle(_ call: FlutterMethodCall, reply: @escaping FlutterResult) {
    switch call.method {
    case "authorize":
      guard let request = QqConsentPolicy.Request(call.arguments) else {
        reply(QqConsentFailure.invalidArguments.flutterError)
        return
      }
      authorize(request, reply: reply)
    case "cancel":
      guard let arguments = call.arguments as? [String: Any], Set(arguments.keys) == ["attempt"],
            let attempt = QqConsentPolicy.attempt(in: arguments) else {
        reply(QqConsentFailure.invalidArguments.flutterError)
        return
      }
      if let pending, pending.attempt == attempt { finish(pending.id, value: nil) }
      reply(nil)
    default:
      reply(FlutterMethodNotImplemented)
    }
  }

  private func authorize(_ request: QqConsentPolicy.Request, reply: @escaping FlutterResult) {
    guard pending == nil else {
      reply(QqConsentFailure.busy.flutterError)
      return
    }
    let nonces = [request.attempt, request.state].map { SHA256.hash(data: Data($0.utf8)) }
    guard usedNonces.isDisjoint(with: nonces) else {
      reply(QqConsentFailure.invalidArguments.flutterError)
      return
    }
    usedNonces.formUnion(nonces)

    let id = UUID()
    let timeout = Task { [weak self, timeoutNanoseconds] in
      do {
        try await Task.sleep(nanoseconds: timeoutNanoseconds)
        self?.finish(id, value: QqConsentFailure.timeout.flutterError)
      } catch {
        // Finishing the request cancels this timer.
      }
    }
    pending = Pending(id: id, attempt: request.attempt, state: request.state, reply: reply, timeout: timeout)
    pending?.setup = Task { [weak self] in await self?.prepare(request, id: id) }
  }

  private func prepare(_ request: QqConsentPolicy.Request, id: UUID) async {
    guard pending?.id == id else { return }
    guard let rules = try? await loadRules() else {
      finish(id, value: QqConsentFailure.loadFailed.flutterError)
      return
    }
    guard pending?.id == id else { return }

    let store = WKWebsiteDataStore.nonPersistent()
    for cookie in request.cookies {
      await store.httpCookieStore.setCookie(cookie)
      guard pending?.id == id else {
        clear(store)
        return
      }
    }
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = store
    configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
    configuration.upgradeKnownHostsToHTTPS = false
    configuration.userContentController.add(rules)
    let webView = WKWebView(frame: .zero, configuration: configuration)
    webView.navigationDelegate = self
    webView.uiDelegate = self
    let panel = AccountPanel(title: "QQ 授权", webView: webView) { [weak self] in
      self?.finish(id, value: nil)
    }
    pending?.browser = Browser(webView: webView, panel: panel)
    pending?.setup = nil
    var page = URLRequest(url: request.page, cachePolicy: .reloadIgnoringLocalCacheData)
    page.setValue("no-store", forHTTPHeaderField: "Cache-Control")
    guard webView.load(page) != nil else {
      finish(id, value: QqConsentFailure.loadFailed.flutterError)
      return
    }
    if pending?.id == id { panel.show() }
  }

  private func finish(_ id: UUID, value: Any?) {
    guard let current = pending, current.id == id else { return }
    pending = nil
    current.setup?.cancel()
    current.timeout.cancel()
    if let sheet = current.loginAlert?.window { sheet.sheetParent?.endSheet(sheet) }
    if let browser = current.browser {
      browser.webView.navigationDelegate = nil
      browser.webView.uiDelegate = nil
      browser.webView.stopLoading()
      browser.panel.close()
      clear(browser.webView.configuration.websiteDataStore)
    }
    current.reply(value)
  }

  private func clear(_ store: WKWebsiteDataStore) {
    store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
  }

  private func currentBrowser(_ webView: WKWebView) -> Pending? {
    guard let pending, pending.browser?.webView === webView else { return nil }
    return pending
  }

  private func destination(for action: WKNavigationAction, pending: Pending) -> QqConsentPolicy.Destination {
    QqConsentPolicy.navigation(
      action.request.url, state: pending.state, sourceIsMain: action.sourceFrame.isMainFrame,
      targetIsMain: action.targetFrame?.isMainFrame, isDownload: action.shouldPerformDownload,
      sourceURL: action.sourceFrame.request.url, loginEnabled: pending.loginEnabled
    )
  }

  func webView(
    _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
  ) {
    guard let current = currentBrowser(webView) else {
      decisionHandler(.cancel)
      return
    }
    switch destination(for: action, pending: current) {
    case .ignore:
      decisionHandler(.cancel)
    case .allow:
      decisionHandler(.allow)
    case .callback(let location):
      decisionHandler(.cancel)
      finish(current.id, value: location)
    case .rejected(let failure):
      decisionHandler(.cancel)
      finish(current.id, value: failure.flutterError)
    }
  }

  func webView(
    _ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
    decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
  ) {
    guard let current = currentBrowser(webView), let url = response.response.url else {
      decisionHandler(.cancel)
      return
    }
    let allowed = response.isForMainFrame
      ? QqConsentPolicy.destination(url, state: current.state) == .allow
      : current.loginEnabled && QqConsentPolicy.isLoginFrameURL(url)
    guard allowed,
          response.canShowMIMEType, let http = response.response as? HTTPURLResponse,
          !(http.value(forHTTPHeaderField: "Content-Disposition") ?? "").lowercased().contains("attachment") else {
      decisionHandler(.cancel)
      if response.isForMainFrame { finish(current.id, value: QqConsentFailure.navigationBlocked.flutterError) }
      return
    }
    guard (200..<300).contains(http.statusCode) else {
      decisionHandler(.cancel)
      let failure: QqConsentFailure
      switch http.statusCode {
      case 401: failure = .reauthenticationRequired
      case 403: failure = .authorizationDenied
      default: failure = .loadFailed
      }
      if response.isForMainFrame { finish(current.id, value: failure.flutterError) }
      return
    }
    decisionHandler(.allow)
  }

  func webView(
    _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
    for action: WKNavigationAction, windowFeatures: WKWindowFeatures
  ) -> WKWebView? {
    if let current = currentBrowser(webView), action.sourceFrame.isMainFrame {
      if case .rejected(let failure) = destination(for: action, pending: current) {
        finish(current.id, value: failure.flutterError)
      }
    }
    return nil
  }

  func webView(
    _ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
    completionHandler: @escaping @MainActor (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
  ) {
    let current = currentBrowser(webView)
    let disposition = QqConsentPolicy.authenticationDisposition(
      for: challenge.protectionSpace, isCurrentBrowser: current != nil, loginEnabled: current?.loginEnabled == true
    )
    completionHandler(disposition, nil)
  }

  func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
    if currentBrowser(webView) != nil { pending?.navigation = navigation }
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    guard let current = currentBrowser(webView), !current.loginEnabled, current.loginAlert == nil,
          let navigation, current.navigation === navigation,
          let page = webView.url, QqConsentPolicy.isConsentPage(page) else { return }
    let id = current.id

    webView.evaluateJavaScript(QqConsentPolicy.requiresLoginScript, in: nil, in: .page) {
      [weak self, weak webView] result in
      guard let self, let webView, let active = self.currentBrowser(webView), active.id == id,
            active.navigation === navigation, webView.url == page,
            case .success(let required) = result, required as? Bool == true else { return }
      self.offerOfficialLogin(webView, page: page, id: active.id)
    }
  }

  private func offerOfficialLogin(_ webView: WKWebView, page: URL, id: UUID) {
    guard pending?.id == id, pending?.loginAlert == nil, let window = webView.window else { return }
    let alert = NSAlert()
    alert.messageText = "QQ 互联要求重新登录"
    alert.informativeText = "可在这个窗口继续 QQ 官方扫码。本次授权仍会在同一个窗口完成。"
    alert.addButton(withTitle: "继续 QQ 登录")
    alert.addButton(withTitle: "取消")
    pending?.loginAlert = alert
    alert.beginSheetModal(for: window) { [weak self, weak webView] response in
      guard let self, let webView, self.currentBrowser(webView)?.id == id else { return }
      self.pending?.loginAlert = nil
      guard response == .alertFirstButtonReturn else {
        self.finish(id, value: nil)
        return
      }
      self.pending?.setup = Task { [weak self, weak webView] in
        guard let self, let webView else { return }
        await self.enableOfficialLogin(webView, page: page, id: id)
      }
    }
  }

  private func enableOfficialLogin(_ webView: WKWebView, page: URL, id: UUID) async {
    let rules = try? await WKContentRuleListStore.default().compileContentRuleList(
      forIdentifier: "xlmusic-qq-consent-login-v4",
      encodedContentRuleList: QqConsentPolicy.contentRules(loginEnabled: true)
    )
    guard currentBrowser(webView)?.id == id else { return }
    guard let rules, webView.url == page else {
      finish(id, value: QqConsentFailure.loadFailed.flutterError)
      return
    }
    let controller = webView.configuration.userContentController
    controller.removeAllContentRuleLists()
    controller.add(rules)
    pending?.loginEnabled = true
    pending?.setup = nil
    var request = URLRequest(url: page, cachePolicy: .reloadIgnoringLocalCacheData)
    request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
    if webView.load(request) == nil { finish(id, value: QqConsentFailure.loadFailed.flutterError) }
  }

  func webViewDidClose(_ webView: WKWebView) {
    if let current = currentBrowser(webView) { finish(current.id, value: nil) }
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    if let current = currentBrowser(webView) { finish(current.id, value: QqConsentFailure.loadFailed.flutterError) }
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    handleLoadFailure(webView, error: error)
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    handleLoadFailure(webView, error: error)
  }

  private func handleLoadFailure(_ webView: WKWebView, error: Error) {
    guard let current = currentBrowser(webView),
          (error as? URLError)?.code != .cancelled else { return }
    finish(current.id, value: QqConsentFailure.loadFailed.flutterError)
  }
}
