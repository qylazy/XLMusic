import AppKit
import FlutterMacOS
import MusicKit
import WebKit

@MainActor
final class AccountBridge {
  private struct Browser {
    let id: UUID
    let panel: AccountPanel
    let webView: WKWebView
    let navigation: AccountNavigation
  }

  private struct SnapshotRequest {
    let id: UUID
    let browserID: UUID
    let navigationRevision: UUID
    let task: Task<[String: Any], Error>
  }

  private struct QQSignInRequest {
    let attempt: AccountSiteReader.QQSignIn.Attempt
    let browserID: UUID
    let task: Task<AccountSiteReader.QQSignInResult, Error>
  }

  private struct QQLibraryContext {
    let attempt: AccountSiteReader.QQSignIn.Attempt
    let browserID: UUID
    let library: AccountSiteReader.QQLibrary
  }

  private let channel: FlutterMethodChannel
  private let music = AccountMusic()
  private let neteaseVerification = NeteaseVerification()
  private var browsers = [AccountProvider: Browser]()
  private var snapshots = [AccountProvider: SnapshotRequest]()
  private var clearing = [AccountProvider: Task<Void, Error>]()
  private var qqSignIn: QQSignInRequest?
  private var qqLibrary: QQLibraryContext?

  private static let qqSignInBusy = AccountFailure(code: "busy", message: "正在等待手机 QQ 登录")

  private init(channel: FlutterMethodChannel) {
    self.channel = channel
  }

  static func register(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.xinglanzhenke.xlmusic/accounts", binaryMessenger: messenger)
    let bridge = AccountBridge(channel: channel)
    channel.setMethodCallHandler { call, reply in
      Task { @MainActor in
        do {
          let response = try await bridge.handle(call)
          reply(response)
        } catch {
          let failure = error as? AccountFailure ?? AccountMusic.failure(for: error)
          reply(FlutterError(code: failure.code, message: failure.message, details: nil))
        }
      }
    }
  }

  private func handle(_ call: FlutterMethodCall) async throws -> Any? {
    if call.method.hasPrefix("ai") {
      guard let args = call.arguments as? [String: Any] else { throw AccountFailure.invalidArguments }
      if call.method == "aiOpenExternal" {
        guard let raw = args["url"] as? String, let url = AiService.permittedURL(raw)
        else { throw AccountFailure.invalidArguments }
        guard NSWorkspace.shared.open(url) else {
          throw AccountFailure(code: "web_open_failed", message: "无法打开 ChatGPT 授权页面")
        }
        return nil
      }
      guard let name = args["provider"] as? String, let service = AiService(rawValue: name)
      else { throw AccountFailure.invalidArguments }
      switch call.method {
      case "aiSecretRead": return try await AccountKeychain.readAI(service)
      case "aiSecretWrite":
        guard let value = args["value"] as? String else { throw AccountFailure.invalidArguments }
        try await AccountKeychain.writeAI(value, service: service)
      case "aiSecretDelete": try await AccountKeychain.deleteAI(service)
      default: throw AccountFailure.unsupported
      }
      return nil
    }
    if call.method == "openSodaClient" {
      try await SodaClient.open(
        arguments: call.arguments,
        locate: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) },
        isTrusted: SodaClient.hasOfficialSignature,
        launch: { url in
          let configuration = NSWorkspace.OpenConfiguration()
          configuration.allowsRunningApplicationSubstitution = false
          _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        })
      return nil
    }
    guard let arguments = call.arguments as? [String: Any],
          let name = arguments["provider"] as? String,
          let provider = AccountProvider(rawValue: name) else { throw AccountFailure.invalidArguments }

    switch call.method {
    case "desktopConnect", "desktopStatus", "desktopPlaylists", "desktopTracks", "desktopPlay",
         "desktopPause", "desktopResume", "desktopNext", "desktopPrevious":
      return try await AccountDesktop.handle(call.method, provider: provider, arguments: arguments)
    case "qqWebSignIn", "qqWebSignInCancel":
      guard let attempt = AccountSiteReader.QQSignIn.Attempt(arguments) else {
        throw AccountFailure.invalidArguments
      }
      if call.method == "qqWebSignIn" { return try await qqWebSignIn(attempt) }
      if qqSignIn?.attempt == attempt || qqLibrary?.attempt == attempt { closeBrowser(for: .qq) }
    case "qqLibraryPage":
      let request = try AccountSiteReader.QQPageRequest(arguments)
      return try await withQQLibrary { try await $0.page(request, in: $1) }
    case "qqStreamUri":
      let request = try AccountSiteReader.QQStreamRequest(arguments)
      return try await withQQLibrary { try await $0.stream(request, in: $1) }
    case "qqSetFavorite":
      let request = try AccountSiteReader.QQFavoriteRequest(arguments)
      try await withQQLibrary { try await $0.setFavorite(request, in: $1) }
    case "neteaseVerify", "neteaseVerifyCancel":
      guard let attempt = NeteaseVerification.Attempt(arguments) else {
        throw AccountFailure.invalidArguments
      }
      if call.method == "neteaseVerify" { return try await neteaseVerification.verify(attempt) }
      neteaseVerification.cancel(attempt)
    case "secretRead":
      return try await AccountKeychain.read(provider)
    case "secretWrite":
      guard let value = arguments["value"] as? String else { throw AccountFailure.invalidArguments }
      try await AccountKeychain.write(value, for: provider)
    case "secretDelete":
      try await AccountKeychain.delete(provider)
    case "openExternal":
      guard provider == .spotify else { throw AccountFailure.unsupported }
      guard let rawURL = arguments["url"] as? String, let url = provider.externalURL(rawURL) else {
        throw AccountFailure.invalidArguments
      }
      guard NSWorkspace.shared.open(url) else {
        throw AccountFailure(code: "web_open_failed", message: "无法打开 Spotify 网页")
      }
    case "webOpen", "webClear", "webClose", "webSnapshot", "webNavigate":
      guard let website = provider.website else { throw AccountFailure.unsupported }
      switch call.method {
      case "webOpen":
        try openBrowser(for: provider, website: website)
      case "webNavigate":
        guard let destination = arguments["destination"] as? String else { throw AccountFailure.invalidArguments }
        try openBrowser(for: provider, website: website, destination: destination)
      case "webSnapshot":
        return try await webSnapshot(for: provider)
      case "webClear":
        try await clearBrowser(for: provider, website: website)
      default:
        closeBrowser(for: provider)
      }
    case "appleStatus", "appleAuthorize":
      guard provider == .apple else { throw AccountFailure.unsupported }
      guard #available(macOS 14.0, *) else { return "unavailable" }
      if call.method == "appleStatus", MusicAuthorization.currentStatus == .notDetermined {
        return "notDetermined"
      }
      return await music.status(requestAuthorization: call.method == "appleAuthorize")
    case "applePlaylists", "appleLikes", "appleRecommendations", "appleSearch", "appleTracks", "applePlay", "applePause", "appleResume":
      guard provider == .apple else { throw AccountFailure.unsupported }
      guard #available(macOS 14.0, *) else { throw AccountFailure.musicUnavailable }
      if call.method != "applePause", MusicAuthorization.currentStatus != .authorized {
        throw AccountFailure.musicUnauthorized
      }
      switch call.method {
      case "applePlaylists":
        return try await music.playlists(AccountPage(arguments))
      case "appleLikes":
        return try music.likes(AccountPage(arguments))
      case "appleRecommendations":
        return try await music.recommendations(AccountPage(arguments))
      case "appleSearch":
        guard let query = arguments["query"] as? String, !query.isEmpty, query.count <= 120 else {
          throw AccountFailure.invalidArguments
        }
        return try await music.search(query, page: AccountPage(arguments), artists: arguments["artists"] as? Bool ?? false)
      case "appleTracks", "applePlay":
        guard let value = arguments["id"] as? String else { throw AccountFailure.invalidArguments }
        let id = try AccountMusicID(value)
        if call.method == "appleTracks" { return try await music.tracks(in: id, page: AccountPage(arguments)) }
        try await music.play(id)
      case "applePause":
        try await music.pause()
      default:
        try await music.resume()
      }
    default:
      return FlutterMethodNotImplemented
    }
    return nil
  }

  private func openBrowser(
    for provider: AccountProvider, website: AccountWebsite, destination: String? = nil
  ) throws {
    guard clearing[provider] == nil else { throw AccountFailure.webClearing }
    if provider == .qq, qqSignIn != nil { throw Self.qqSignInBusy }
    if let browser = browsers[provider] {
      if let destination { try navigate(browser, provider: provider, destination: destination) }
      browser.panel.show()
      return
    }

    let browser = makeBrowser(for: provider, website: website)
    if let destination {
      try navigate(browser, provider: provider, destination: destination)
    } else {
      browser.webView.load(URLRequest(url: website.entryURL))
    }
    browsers[provider] = browser
    browser.panel.show()
  }

  private func makeBrowser(
    for provider: AccountProvider, website: AccountWebsite, store: WKWebsiteDataStore? = nil
  ) -> Browser {
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = store ?? dataStore(for: website)
    configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
    let webView = WKWebView(frame: .zero, configuration: configuration)
    let id = UUID()
    let navigation = AccountNavigation(website: website) { [weak self] notify, defaultQQRedirect in
      guard let self, let browser = self.browsers[provider], browser.id == id else { return }
      self.snapshots[provider]?.task.cancel()
      let hadLibrary = self.qqLibrary?.browserID == id
      let keepsLibrary = defaultQQRedirect && hadLibrary
      if !keepsLibrary { self.invalidateQQLibrary(browserID: id) }
      // The one-shot sign-in owns these revisions until it replies with its final snapshot.
      if notify || hadLibrary, !keepsLibrary, browser.navigation.qqSignIn == nil {
        self.channel.invokeMethod("webInvalidated", arguments: ["provider": provider.rawValue])
      }
    }
    webView.navigationDelegate = navigation
    webView.uiDelegate = navigation
    navigation.observeURL(of: webView)

    let panel = AccountPanel(title: website.title, webView: webView) { [weak self] in
      guard let self, self.browsers[provider]?.id == id else { return }
      _ = self.removeBrowser(for: provider)
      self.channel.invokeMethod("webClosed", arguments: ["provider": provider.rawValue])
    }
    return Browser(id: id, panel: panel, webView: webView, navigation: navigation)
  }

  private func beginQQSignIn(_ attempt: AccountSiteReader.QQSignIn.Attempt) throws -> QQSignInRequest {
    guard qqSignIn?.attempt != attempt else { throw Self.qqSignInBusy }
    guard clearing[.qq] == nil else { throw AccountFailure.webClearing }
    let site = AccountSiteReader.Site.qq
    let login = try site.destination("login")
    // Keep the QQ-only WebKit store and start with a fresh document and navigation history.
    let store = browsers[.qq]?.webView.configuration.websiteDataStore
    closeBrowser(for: .qq)
    let browser = makeBrowser(for: .qq, website: site.website, store: store)
    let signIn = AccountSiteReader.QQSignIn()
    browser.navigation.qqSignIn = signIn
    browsers[.qq] = browser
    guard browser.webView.load(URLRequest(url: login)) != nil else {
      closeBrowser(for: .qq)
      throw AccountFailure.webNavigateFailed
    }

    let task = Task { [weak webView = browser.webView, weak navigation = browser.navigation] in
      guard let webView, let navigation else { throw AccountFailure.webClosed }
      return try await signIn.snapshot(webView, revision: { navigation.revision })
    }
    let request = QQSignInRequest(attempt: attempt, browserID: browser.id, task: task)
    qqSignIn = request
    browser.panel.show()
    return request
  }

  private func qqWebSignIn(_ attempt: AccountSiteReader.QQSignIn.Attempt) async throws -> [String: Any] {
    let request = try beginQQSignIn(attempt)
    let result = await request.task.result
    guard qqSignIn?.browserID == request.browserID, let browser = browsers[.qq], browser.id == request.browserID else {
      throw AccountFailure(code: "cancelled", message: "已取消手机 QQ 登录")
    }
    do {
      let snapshot = try result.get()
      guard browser.navigation.revision == snapshot.revision,
            let url = browser.webView.url, AccountSiteReader.Site.qq.isQQPersonal(url) else {
        throw AccountFailure.webChanged
      }
      qqSignIn = nil
      browser.navigation.qqSignIn = nil
      if let library = snapshot.library {
        qqLibrary = QQLibraryContext(attempt: attempt, browserID: browser.id, library: library)
      }
      browser.webView.window?.orderOut(nil)
      return snapshot.value
    } catch {
      closeBrowser(for: .qq)
      throw error
    }
  }

  private func withQQLibrary<T>(
    _ operation: (AccountSiteReader.QQLibrary, WKWebView) async throws -> T
  ) async throws -> T {
    guard let browser = browsers[.qq] else { throw AccountFailure.webClosed }
    if qqSignIn != nil || browser.navigation.qqLibraryInvalidated { throw AccountFailure.webChanged }
    guard let context = qqLibrary, context.browserID == browser.id else {
      throw AccountSiteReader.QQLibrary.unavailable
    }
    let outcome: Result<T, Error>
    do {
      outcome = .success(try await operation(context.library, browser.webView))
    } catch {
      outcome = .failure(error)
    }
    guard let current = browsers[.qq] else { throw AccountFailure.webClosed }
    guard current.id == browser.id, qqLibrary?.library === context.library else {
      throw AccountFailure.webChanged
    }
    if !context.library.active {
      invalidateQQLibrary(browserID: browser.id)
      channel.invokeMethod("webInvalidated", arguments: ["provider": AccountProvider.qq.rawValue])
      throw AccountFailure.webChanged
    }
    return try outcome.get()
  }

  private func invalidateQQLibrary(browserID: UUID) {
    guard let context = qqLibrary, context.browserID == browserID else { return }
    context.library.invalidate()
    qqLibrary = nil
    if let browser = browsers[.qq], browser.id == browserID { browser.navigation.qqLibraryInvalidated = true }
  }

  private func navigate(_ browser: Browser, provider: AccountProvider, destination: String) throws {
    do {
      try AccountSiteReader.open(browser.webView, provider: provider.rawValue, destination: destination)
      browser.navigation.invalidateSnapshot()
    } catch {
      throw error as? AccountFailure ?? AccountFailure.webNavigateFailed
    }
  }

  private func beginSnapshot(for provider: AccountProvider) throws -> SnapshotRequest {
    if provider == .qq, qqSignIn != nil { throw Self.qqSignInBusy }
    guard let browser = browsers[provider] else { throw AccountFailure.webClosed }
    let previous = snapshots[provider]?.task
    previous?.cancel()
    let task = Task { [weak webView = browser.webView] in
      // Let an older read release its web view before a replacement can complete.
      _ = await previous?.result
      try Task.checkCancellation()
      guard let webView else { throw AccountFailure.webClosed }
      return try await AccountSiteReader.snapshot(webView, provider: provider.rawValue)
    }
    let request = SnapshotRequest(
      id: UUID(), browserID: browser.id, navigationRevision: browser.navigation.revision, task: task)
    snapshots[provider] = request
    return request
  }

  private func webSnapshot(for provider: AccountProvider) async throws -> [String: Any] {
    let request = try beginSnapshot(for: provider)
    let result = await request.task.result
    defer {
      if snapshots[provider]?.id == request.id { snapshots.removeValue(forKey: provider) }
    }
    guard let browser = browsers[provider], browser.id == request.browserID else {
      throw AccountFailure.webClosed
    }
    guard snapshots[provider]?.id == request.id, browser.navigation.revision == request.navigationRevision else {
      throw AccountFailure.webChanged
    }
    do {
      return try result.get()
    } catch {
      throw error as? AccountFailure ?? AccountFailure.webSnapshotFailed
    }
  }

  private func removeBrowser(for provider: AccountProvider) -> Browser? {
    guard let browser = browsers.removeValue(forKey: provider) else { return nil }
    invalidateQQLibrary(browserID: browser.id)
    if provider == .qq, qqSignIn?.browserID == browser.id {
      qqSignIn?.task.cancel()
      qqSignIn = nil
    }
    snapshots[provider]?.task.cancel()
    browser.navigation.deactivate()
    browser.webView.stopLoading()
    browser.webView.navigationDelegate = nil
    browser.webView.uiDelegate = nil
    return browser
  }

  private func closeBrowser(for provider: AccountProvider) {
    autoreleasepool { removeBrowser(for: provider)?.panel.close() }
  }

  private func clearBrowser(for provider: AccountProvider, website: AccountWebsite) async throws {
    if let operation = clearing[provider] {
      try await operation.value
      return
    }
    let pendingSnapshot = snapshots[provider]?.task
    let pendingSignIn = provider == .qq ? qqSignIn?.task : nil
    closeBrowser(for: provider)
    // On older systems the nonpersistent store belongs to the closed web view.
    let operation = Task {
      _ = await pendingSnapshot?.result
      _ = await pendingSignIn?.result
      guard #available(macOS 14.0, *) else { return }
      // A clear can be the first WebKit call after launch. Initialize WebKit with a temporary store.
      _ = WKWebsiteDataStore.nonPersistent()
      // WebKit may take a short time to release the store after a web view is closed.
      let retryDelays: [UInt64] = [0, 100_000_000, 200_000_000, 400_000_000]
      for delay in retryDelays {
        if delay > 0 { try await Task.sleep(nanoseconds: delay) }
        do {
          try await WKWebsiteDataStore.remove(forIdentifier: website.storeID)
          return
        } catch {
          continue
        }
      }
      throw AccountFailure.webClearFailed
    }
    clearing[provider] = operation
    defer { clearing.removeValue(forKey: provider) }
    try await operation.value
  }

  private func dataStore(for website: AccountWebsite) -> WKWebsiteDataStore {
    if #available(macOS 14.0, *) {
      return WKWebsiteDataStore(forIdentifier: website.storeID)
    }
    return WKWebsiteDataStore.nonPersistent()
  }
}

@MainActor
private final class AccountNavigation: NSObject, WKNavigationDelegate, WKUIDelegate {
  private let website: AccountWebsite
  private let onInvalidated: (Bool, Bool) -> Void
  private var urlObservation: NSKeyValueObservation?
  private var isActive = true
  private(set) var revision = UUID()
  var qqSignIn: AccountSiteReader.QQSignIn?
  var qqLibraryInvalidated = false

  init(website: AccountWebsite, onInvalidated: @escaping (Bool, Bool) -> Void) {
    self.website = website
    self.onInvalidated = onInvalidated
  }

  func observeURL(of webView: WKWebView) {
    urlObservation = webView.observe(\.url, options: [.old, .new]) { [weak self] _, change in
      // WebKit updates this property on the main thread. Observe same-document routes as well.
      let destination = change.newValue ?? nil
      guard let previous = change.oldValue ?? nil, previous != destination else { return }
      MainActor.assumeIsolated {
        self?.qqSignIn?.navigationChanged(leavingProfile: destination.map(AccountSiteReader.Site.qq.isQQPersonal) != true)
        let defaultQQRedirect = destination != nil && AccountSiteReader.Site.qq.defaultQQFavorites(from: previous) == destination
        self?.invalidateSnapshot(notify: true, defaultQQRedirect: defaultQQRedirect)
      }
    }
  }

  func deactivate() {
    isActive = false
    qqSignIn?.terminate()
    qqSignIn = nil
    urlObservation?.invalidate()
    urlObservation = nil
  }

  func invalidateSnapshot(notify: Bool = false, defaultQQRedirect: Bool = false) {
    guard isActive else { return }
    revision = UUID()
    qqSignIn?.navigationChanged()
    onInvalidated(notify, defaultQQRedirect)
  }

  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
    let isSubframe = action.targetFrame?.isMainFrame == false
    if !isSubframe, let qqSignIn {
      let ownProfile = action.request.url.map(AccountSiteReader.Site.qq.isQQPersonal) == true
      qqSignIn.navigationChanged(leavingProfile: !ownProfile || action.navigationType != .other)
    }
    guard isActive, !action.shouldPerformDownload,
          website.allowsNavigation(to: action.request.url, isSubframe: isSubframe) else { return .cancel }
    if !isSubframe { invalidateSnapshot() }
    return .allow
  }

  func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
    guard isActive, response.canShowMIMEType,
          website.allowsNavigation(to: response.response.url, isSubframe: !response.isForMainFrame)
    else { return .cancel }
    return .allow
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    qqSignIn?.terminate()
    invalidateSnapshot(notify: true)
  }

  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
    qqSignIn?.didCommit(webView.url)
  }

  func webView(
    _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
    for action: WKNavigationAction, windowFeatures: WKWindowFeatures
  ) -> WKWebView? {
    if isActive, action.targetFrame == nil, action.request.httpMethod == "GET", website.allows(action.request.url) {
      webView.load(action.request)
    }
    return nil
  }
}
