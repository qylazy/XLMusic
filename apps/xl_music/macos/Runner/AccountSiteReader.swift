import Foundation
import CoreFoundation
import WebKit

/// Operates on the caller's provider-specific web view. The caller owns its navigation policy and login lifecycle.
@MainActor
enum AccountSiteReader {
  struct QQSignInResult {
    let value: [String: Any]
    let revision: UUID
    let library: QQLibrary?
  }

  static func snapshot(_ webView: WKWebView, provider: String) async throws -> [String: Any] {
    try await snapshot(webView, site: Site(provider: provider)).value
  }

  @MainActor
  final class QQSignIn {
    struct Attempt: Equatable {
      private let value: String

      init?(_ arguments: [String: Any]) {
        guard arguments.count == 2, arguments["provider"] as? String == "qq",
              let value = arguments["attempt"] as? String, value.utf8.count == 32,
              value.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
          return nil
        }
        self.value = value
      }
    }

    private enum Page {
      case waitingForCallback, waitingForProfile, profile, supplementing, terminated
    }

    private var page = Page.waitingForCallback
    private var profileDeadline: UInt64?
    private var verificationRead: Read?
    private var supplements = [QQSupplement]()
    private let loginTimeout: UInt64
    private let libraryTimeout: UInt64
    private let supplementTimeout: UInt64
    private let makeSupplementView: (WKWebViewConfiguration) -> WKWebView

    init(
      loginTimeout: UInt64 = 120_000_000_000, libraryTimeout: UInt64 = 25_000_000_000,
      supplementTimeout: UInt64 = 3_000_000_000,
      makeSupplementView: ((WKWebViewConfiguration) -> WKWebView)? = nil
    ) {
      self.loginTimeout = loginTimeout
      self.libraryTimeout = libraryTimeout
      self.supplementTimeout = supplementTimeout
      self.makeSupplementView = makeSupplementView ?? {
        WKWebView(frame: CGRect(x: 0, y: 0, width: 1024, height: 768), configuration: $0)
      }
    }

    func didCommit(_ url: URL?) {
      guard page != .terminated else { return }
      if page == .supplementing || (page == .profile && url.map(Site.qq.isQQPersonal) != true) {
        terminate()
        return
      }
      if let url, Site.qq.isQQCallback(url) {
        page = .waitingForProfile
      } else if page != .waitingForCallback {
        if let url, Site.qq.isQQPersonal(url) {
          page = .profile
          if profileDeadline == nil {
            profileDeadline = DispatchTime.now().uptimeNanoseconds + libraryTimeout
          }
        } else if url != Site.qq.website.entryURL {
          page = .waitingForCallback
        }
      }
    }

    func navigationChanged(leavingProfile: Bool = false) {
      if page == .supplementing || (page == .profile && leavingProfile) {
        terminate()
      } else {
        verificationRead?.finish(.success([:]))
      }
    }

    func terminate() {
      page = .terminated
      verificationRead?.finish(.failure(AccountFailure.webChanged))
      verificationRead = nil
      for supplement in supplements { supplement.stop() }
      supplements.removeAll()
    }

    private enum VerificationStage: String {
      case waiting, unsupported, notSignedIn = "not_signed_in", unavailable
      case missingFields = "missing_fields", expired, forbidden

      var message: String {
        switch self {
        case .waiting: return "已返回 QQ 音乐，官网本人资料尚未就绪"
        case .unsupported: return "已返回 QQ 音乐，官网账号核验组件尚未就绪"
        case .notSignedIn: return "已返回 QQ 音乐，官网会话尚未就绪"
        case .unavailable: return "已返回 QQ 音乐，官网本人资料接口未响应"
        case .missingFields: return "已返回 QQ 音乐，官网本人资料缺少核验字段"
        case .expired: return "已返回 QQ 音乐，官网会话已失效"
        case .forbidden: return "已返回 QQ 音乐，官网拒绝读取本人资料"
        }
      }

      var failure: AccountFailure { AccountFailure(code: "timeout", message: message) }
    }

    func snapshot(
      _ webView: WKWebView, revision: () -> UUID
    ) async throws -> QQSignInResult {
      defer { terminate() }
      let loginDeadline = DispatchTime.now().uptimeNanoseconds + loginTimeout
      var stage = VerificationStage.waiting
      var retryDelay: UInt64 = 300_000_000
      while true {
        try Task.checkCancellation()
        if page == .terminated { throw AccountFailure.webChanged }
        let now = DispatchTime.now().uptimeNanoseconds
        let deadline = profileDeadline ?? loginDeadline
        guard now < deadline else {
          if page == .waitingForCallback && profileDeadline == nil {
            throw AccountFailure(code: "timeout", message: "等待手机 QQ 登录超时，请重新扫码")
          }
          throw stage.failure
        }
        // The website can reach the profile through a same-document router transition.
        if page == .waitingForProfile, let url = webView.url, Site.qq.isQQPersonal(url) {
          didCommit(url)
          continue
        }
        if page == .profile, let url = webView.url, Site.qq.isQQPersonal(url) {
          let currentRevision = revision()
          var initial = try await AccountSiteReader.snapshot(
            webView, site: .qq, personalQQ: true, allowLoading: true, timeout: min(800_000_000, deadline - now))
          func stillOnLanding() -> Bool {
            page == .profile && currentRevision == revision() && url == webView.url
          }
          let verificationTime = DispatchTime.now().uptimeNanoseconds
          if stillOnLanding(), verificationTime < deadline {
            let reply = try await verify(on: webView, at: url, avatar: initial.qqIdentity?.avatar ?? "",
                                         timeout: min(11_000_000_000, deadline - verificationTime))
            if stillOnLanding() {
              let status = reply["status"] as? String
              if status == "web_changed" { throw AccountFailure.webChanged }
              if status == "ok", let identity = QQIdentity(reply) {
                let receivedAt = DispatchTime.now().uptimeNanoseconds
                if initial.qqIdentity == nil, !identity.avatar.isEmpty, receivedAt < deadline {
                  initial = try await AccountSiteReader.snapshot(webView, site: .qq, personalQQ: true,
                    allowLoading: true, timeout: min(800_000_000, deadline - receivedAt))
                  guard stillOnLanding() else { continue }
                }
                let bound = initial.isSignedIn && !identity.avatar.isEmpty
                  && initial.qqIdentity?.avatar == identity.avatar && initial.qqIdentity?.name == identity.name
                let name = safeDisplayName(identity.name)
                if !bound {
                  let value = result(.signedIn, "已确认 QQ 音乐本人账号，正在读取曲库", name: name)
                  return QQSignInResult(value: value, revision: currentRevision,
                    library: QQLibrary(identity: identity, url: url, playlistIDs: []))
                }

                let missing = QQProfileView.allCases.filter { !$0.isCurrent(url) && !$0.isReady(initial) }
                let hasContent = QQProfileView.favorites.isCurrent(url) ? QQProfileView.favorites.isReady(initial)
                  : QQProfileView.playlists.isReady(initial) || !initial.tracks.isEmpty
                let remaining = deadline - min(deadline, DispatchTime.now().uptimeNanoseconds)
                // Give a bound profile time to render the rows used by the initial snapshot.
                if hasContent || remaining <= min(libraryTimeout / 4, 600_000_000) {
                  let completion = missing.isEmpty ? (value: initial.value, playlistIDs: initial.qqPlaylistIDs)
                    : try await complete(initial, missing: missing, on: webView, at: url,
                                         revision: { currentRevision == revision() }, deadline: deadline)
                  if completion.playlistIDs != initial.qqPlaylistIDs
                      || (completion.value["showsFavorites"] as? Bool) != (initial.value["showsFavorites"] as? Bool) {
                    let now = DispatchTime.now().uptimeNanoseconds
                    guard now < deadline else { throw VerificationStage.unavailable.failure }
                    let latest = try await verify(on: webView, at: url, avatar: identity.avatar,
                                                  key: identity.accountKey, timeout: min(11_000_000_000, deadline - now))
                    guard page == .supplementing, currentRevision == revision(), url == webView.url else {
                      throw AccountFailure.webChanged
                    }
                    switch latest["status"] as? String {
                    case "ok": break
                    case "expired", "not_signed_in", "web_changed": throw AccountFailure.webChanged
                    case "forbidden": throw VerificationStage.forbidden.failure
                    default: throw VerificationStage.unavailable.failure
                    }
                  }
                  var value = completion.value
                  value["name"] = name
                  value["historyAccountKey"] = identity.accountKey
                  return QQSignInResult(value: value, revision: currentRevision,
                    library: QQLibrary(identity: identity, url: url, playlistIDs: completion.playlistIDs))
                }
              } else if let status, let reported = VerificationStage(rawValue: status) {
                stage = reported
              } else if stage == .waiting || stage == .unsupported || stage == .notSignedIn {
                stage = status == "ok" ? .missingFields : .unavailable
              }
              if stage == .expired || stage == .forbidden { throw stage.failure }
            }
          }
        }
        let remaining = deadline - min(deadline, DispatchTime.now().uptimeNanoseconds)
        let delay = page == .profile ? retryDelay : 200_000_000
        if page == .profile { retryDelay = min(retryDelay * 2, 1_200_000_000) }
        try await Task.sleep(nanoseconds: min(remaining, delay))
      }
    }

    private func verify(
      on webView: WKWebView, at url: URL, avatar: String, key: String = "", timeout: UInt64
    ) async throws -> [String: Any] {
      let read = Read()
      verificationRead = read
      defer { verificationRead = nil }
      let reply = try await runQQRequest([
        "expected": url.absoluteString, "section": "verify", "offset": 0, "limit": 1, "itemID": "",
        "ownerAvatar": avatar, "ownerKey": key,
      ], in: webView, read: read, timeout: timeout)
      try Task.checkCancellation()
      return reply
    }

    private func complete(
      _ initial: PageSnapshot, missing: [QQProfileView], on webView: WKWebView, at url: URL,
      revision: () -> Bool, deadline profileDeadline: UInt64
    ) async throws -> (value: [String: Any], playlistIDs: Set<String>) {
      let now = DispatchTime.now().uptimeNanoseconds
      let deadline = min(profileDeadline, now + supplementTimeout)
      guard now < deadline else { return (initial.value, initial.qqPlaylistIDs) }
      let readDeadline = deadline - (deadline - now) / 4
      page = .supplementing
      for kind in missing {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = webView.configuration.websiteDataStore
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        supplements.append(QQSupplement(kind, webView: makeSupplementView(configuration)))
      }

      func checkLanding() throws {
        try Task.checkCancellation()
        guard page == .supplementing, revision(), webView.url == url else {
          throw AccountFailure.webChanged
        }
      }

      var additions = [QQProfileView: PageSnapshot]()
      while supplements.contains(where: { !$0.finished }) {
        try checkLanding()
        for supplement in supplements where !supplement.finished {
          let now = DispatchTime.now().uptimeNanoseconds
          guard now < readDeadline, supplement.isReadyToRead else { continue }
          let candidate = try await AccountSiteReader.snapshot(
            supplement.webView, site: .qq, personalQQ: true, timeout: min(500_000_000, readDeadline - now))
          try checkLanding()
          guard !supplement.finished, supplement.isReadyToRead,
                DispatchTime.now().uptimeNanoseconds < readDeadline else { continue }
          if candidate.isSignedIn, let identity = candidate.qqIdentity {
            if identity != initial.qqIdentity {
              supplement.stop()
            } else if supplement.kind.isReady(candidate) {
              additions[supplement.kind] = candidate
              supplement.stop()
            }
          }
        }
        let now = DispatchTime.now().uptimeNanoseconds
        if now >= readDeadline || supplements.allSatisfy(\.finished) { break }
        try await Task.sleep(nanoseconds: min(readDeadline - now, 200_000_000))
      }

      try checkLanding()
      for supplement in supplements { supplement.stop() }
      let nowForCheck = DispatchTime.now().uptimeNanoseconds
      guard nowForCheck < deadline else { return (initial.value, initial.qqPlaylistIDs) }
      let latest = try await AccountSiteReader.snapshot(
        webView, site: .qq, personalQQ: true, allowLoading: true, timeout: deadline - nowForCheck)
      try checkLanding()
      if latest.value["state"] as? String == State.signedOut.rawValue
        || (latest.qqIdentity != nil && latest.qqIdentity != initial.qqIdentity) {
        throw AccountFailure.webChanged
      }
      guard latest.isSignedIn, latest.qqIdentity == initial.qqIdentity else {
        return (initial.value, initial.qqPlaylistIDs)
      }

      let playlists = additions[.playlists]?.playlists ?? initial.playlists
      let favorites = additions[.favorites]
      let tracks = favorites?.tracks ?? initial.tracks
      let value = result(.signedIn, playlists.isEmpty && tracks.isEmpty
        ? "当前个人曲库页面没有显示可读取的歌单或曲目" : "已读取官网个人曲库中显示的条目",
        name: initial.value["name"] as? String ?? "", playlists: playlists, tracks: tracks,
        showsFavorites: favorites != nil || initial.value["showsFavorites"] as? Bool == true)
      return (value, additions[.playlists]?.qqPlaylistIDs ?? initial.qqPlaylistIDs)
    }
  }

  private enum QQProfileView: CaseIterable {
    case favorites, playlists

    private var suffix: String { self == .favorites ? "/like/song" : "/create" }

    var url: URL { URL(string: "https://\(Site.qq.website.host)/n/ryqq_v2/profile\(suffix)")! }

    func isCurrent(_ url: URL) -> Bool {
      url.path.hasSuffix(suffix) || url.path.hasSuffix(suffix + "/")
    }

    func isReady(_ snapshot: PageSnapshot) -> Bool {
      switch self {
      case .favorites:
        return snapshot.value["showsFavorites"] as? Bool == true
          && (!snapshot.tracks.isEmpty || snapshot.emptyFavorites)
      case .playlists:
        return !snapshot.playlists.isEmpty || snapshot.emptyPlaylists
      }
    }
  }

  @MainActor
  private final class QQSupplement: NSObject, WKNavigationDelegate {
    let kind: QQProfileView
    let webView: WKWebView
    private(set) var finished = false
    private var allowedRequest = false
    private var loaded = false

    init(_ kind: QQProfileView, webView: WKWebView) {
      self.kind = kind
      self.webView = webView
      super.init()
      webView.navigationDelegate = self
      if webView.load(URLRequest(url: kind.url)) == nil { stop() }
    }

    var isReadyToRead: Bool { loaded && webView.url == kind.url && !webView.isLoading }

    func stop() {
      guard !finished else { return }
      finished = true
      session(for: webView).read?.finish(.success(result(.unknown, "补读已结束")))
      webView.stopLoading()
      webView.navigationDelegate = nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
      guard !finished, !allowedRequest, action.targetFrame?.isMainFrame == true, !action.shouldPerformDownload,
            action.request.httpMethod == "GET", action.request.url == kind.url else { return .cancel }
      allowedRequest = true
      return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
      guard !finished, response.isForMainFrame, response.canShowMIMEType, response.response.url == kind.url
      else { return .cancel }
      if let response = response.response as? HTTPURLResponse, !(200..<300).contains(response.statusCode) {
        return .cancel
      }
      return .allow
    }

    func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) { stop() }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded = true }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { stop() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { stop() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { stop() }
  }

  private struct PageSnapshot {
    let value: [String: Any]
    let qqIdentity: QQIdentity?
    let emptyFavorites: Bool
    let emptyPlaylists: Bool
    let qqPlaylistIDs: Set<String>

    init(_ value: [String: Any], qqEvidence: [String: Any] = [:]) {
      self.value = value
      qqIdentity = QQIdentity(qqEvidence)
      emptyFavorites = qqEvidence["emptyFavorites"] as? Bool == true
      emptyPlaylists = qqEvidence["emptyPlaylists"] as? Bool == true
      let playlists = value["playlists"] as? [[String: String]] ?? []
      qqPlaylistIDs = qqEvidence["qqPlaylistSource"] as? Bool == true
        ? Set(playlists.compactMap { $0["id"] }) : []
    }

    var isSignedIn: Bool { value["state"] as? String == State.signedIn.rawValue }
    var playlists: [[String: String]] { value["playlists"] as? [[String: String]] ?? [] }
    var tracks: [[String: String]] { value["tracks"] as? [[String: String]] ?? [] }
  }

  fileprivate struct QQIdentity: Equatable {
    let name: String
    let avatar: String
    let accountKey: String

    init?(_ evidence: [String: Any]) {
      guard let name = evidence["qqProfileName"] as? String, !name.isEmpty else { return nil }
      let avatar = evidence["qqAvatar"] as? String ?? ""
      let key = evidence["qqAccountKey"] as? String ?? ""
      guard !avatar.isEmpty || key.range(of: #"\A[ue]:[0-9a-f]{64}\z"#, options: .regularExpression) != nil else {
        return nil
      }
      self.name = name
      self.avatar = avatar
      self.accountKey = key
    }
  }

  struct QQPageRequest {
    enum Section: String { case favorites, playlists, tracks, daily }
    let section: Section
    let offset: Int
    let limit: Int
    let playlistID: URL?

    init(_ arguments: [String: Any]) throws {
      guard arguments["provider"] as? String == "qq",
            let name = arguments["section"] as? String, let section = Section(rawValue: name),
            let offset = Self.integer(arguments["offset"]), offset >= 0,
            let limit = Self.integer(arguments["limit"]), (1...100).contains(limit),
            offset <= Int(Int32.max) - limit,
            arguments.count == (section == .tracks ? 5 : 4) else {
        throw AccountFailure.invalidArguments
      }
      if section == .tracks {
        guard let id = arguments["playlistId"] as? String,
              let item = Site.qq.item(id), item.kind == .playlist, item.url.absoluteString == id else {
          throw AccountFailure.invalidArguments
        }
        playlistID = item.url
      } else {
        guard arguments["playlistId"] == nil else { throw AccountFailure.invalidArguments }
        playlistID = nil
      }
      self.section = section
      self.offset = offset
      self.limit = limit
    }

    fileprivate static func integer(_ value: Any?) -> Int? {
      guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
            ["i", "s", "l", "q", "I", "S", "L", "Q", "c", "C"].contains(String(cString: number.objCType))
      else { return nil }
      return Int(number.stringValue)
    }
  }

  struct QQStreamRequest {
    let id: String

    init(_ arguments: [String: Any]) throws {
      guard arguments.count == 2, arguments["provider"] as? String == "qq",
            let raw = arguments["trackId"] as? String else { throw AccountFailure.invalidArguments }
      if let item = Site.qq.item(raw), item.kind == .track, raw == item.url.absoluteString {
        id = item.url.lastPathComponent
      } else {
        guard raw.range(of: #"\A[A-Za-z0-9]{1,32}\z"#, options: .regularExpression) != nil else {
          throw AccountFailure.invalidArguments
        }
        id = raw
      }
    }
  }

  struct QQFavoriteRequest {
    let track: QQStreamRequest
    let favorite: Bool

    init(_ arguments: [String: Any]) throws {
      guard arguments.count == 3, let value = arguments["favorite"] as? NSNumber,
            CFGetTypeID(value) == CFBooleanGetTypeID() else { throw AccountFailure.invalidArguments }
      var trackArguments = arguments
      trackArguments["favorite"] = nil
      track = try QQStreamRequest(trackArguments)
      favorite = value.boolValue
    }
  }

  @MainActor
  final class QQLibrary {
    static let unavailable = AccountFailure(code: "unavailable", message: "QQ 音乐官网暂时无法提供此内容")
    static let forbidden = AccountFailure(code: "forbidden", message: "当前 QQ 音乐账号无权读取此内容")
    private static let streamNotAuthorized = AccountFailure(code: "stream_not_authorized", message: "当前账号没有这首歌曲的完整播放权限")
    private static let streamMissing = AccountFailure(code: "stream_missing", message: "QQ 音乐官网未返回完整播放地址")
    private static let streamUnsafe = AccountFailure(code: "stream_unsafe", message: "QQ 音乐官网返回的音频无法安全播放")
    private static let streamInvalid = AccountFailure(code: "stream_invalid", message: "QQ 音乐官网返回的播放信息异常")

    private let identity: QQIdentity
    private let url: URL
    private let defaultFavoritesURL: URL?
    private var playlistIDs: Set<String>
    private var reads = [UUID: Read]()
    private(set) var active = true

    fileprivate init(identity: QQIdentity, url: URL, playlistIDs: Set<String>) {
      self.identity = identity
      self.url = url
      defaultFavoritesURL = Site.qq.defaultQQFavorites(from: url)
      self.playlistIDs = playlistIDs
    }

    func invalidate() {
      active = false
      playlistIDs.removeAll()
      for read in reads.values { read.finish(.failure(AccountFailure.webChanged)) }
      reads.removeAll()
    }

    func page(_ request: QQPageRequest, in webView: WKWebView) async throws -> [String: Any] {
      guard active else { throw AccountFailure.webChanged }
      if let id = request.playlistID, !playlistIDs.contains(id.absoluteString) { throw Self.forbidden }
      let response = try await read([
        "section": request.section.rawValue,
        "offset": request.offset, "limit": request.limit,
        "itemID": request.playlistID?.lastPathComponent ?? "",
      ], in: webView)
      guard let rows = response["items"] as? [[String: String]], rows.count <= request.limit else {
        throw Self.unavailable
      }
      let kind: Item.Kind = request.section == .playlists ? .playlist : .track
      var normalized = [[String: String]]()
      for row in rows {
        guard let id = row["id"], let item = Site.qq.item(id), item.kind == kind,
              item.url.absoluteString == id, let name = row["name"], !name.isEmpty, name.utf16.count <= 160,
              let subtitle = row["subtitle"], subtitle.utf16.count <= 160 else { throw Self.unavailable }
        var value = ["id": id, "name": name, "subtitle": subtitle]
        if let cover = row["coverUrl"], Self.validCover(cover) { value["coverUrl"] = cover }
        if kind == .track {
          if let album = row["album"], !album.isEmpty, album.utf16.count <= 160 {
            value["album"] = album
          }
          if let duration = row["durationMs"], let milliseconds = Int32(duration), milliseconds > 0 {
            value["durationMs"] = String(milliseconds)
          }
        }
        normalized.append(value)
      }
      var page: [String: Any] = ["items": normalized]
      if let rawNext = response["nextOffset"] {
        // JavaScript has a single number type. WebKit may bridge a whole
        // number as a Double even though Flutter's caller uses an Int.
        guard let number = rawNext as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let next = Int(exactly: number.doubleValue), next > request.offset, next <= Int32.max,
              next - request.offset >= rows.count else { throw Self.unavailable }
        page["nextOffset"] = next
      }
      if kind == .playlist { playlistIDs.formUnion(normalized.compactMap { $0["id"] }) }
      return page
    }

    func stream(_ request: QQStreamRequest, in webView: WKWebView) async throws -> String {
      let response = try await read([
        "section": "stream", "offset": 0, "limit": 1, "itemID": request.id,
      ], in: webView)
      guard let raw = response["url"] as? String else { throw Self.streamInvalid }
      guard raw.utf8.count <= 4096,
            let url = URLComponents(string: raw), url.scheme == "https",
            url.user == nil, url.password == nil, url.port == nil, url.fragment == nil,
            let host = url.host, ["dl", "isure", "isure6", "ws"].contains(where: {
              host == "\($0).stream.qqmusic.qq.com"
            }),
            url.percentEncodedPath.range(
              of: #"\A/M500[A-Za-z0-9]{1,64}\.mp3\z"#, options: .regularExpression) != nil,
            let rawQuery = url.percentEncodedQuery,
            rawQuery.split(separator: "&", omittingEmptySubsequences: false).allSatisfy({ field in
              field.range(
                of: #"\A(?:src=M500[A-Za-z0-9]{14}\.mp3|uin=[A-Za-z0-9_-]*|(?:vkey|guid|fromtag|platform|sdtfrom)=[A-Za-z0-9_-]+)\z"#,
                options: .regularExpression) != nil
            }),
            let query = url.queryItems, query.filter({ $0.name == "vkey" && $0.value?.isEmpty == false }).count == 1,
            Set(query.map(\.name)).count == query.count
      else { throw Self.streamUnsafe }
      return raw
    }

    func setFavorite(_ request: QQFavoriteRequest, in webView: WKWebView) async throws {
      _ = try await read([
        "section": request.favorite ? "favoriteAdd" : "favoriteRemove",
        "offset": 0, "limit": 1, "itemID": request.track.id,
      ], in: webView)
    }

    private static func validCover(_ raw: String) -> Bool {
      guard raw.utf8.count <= 2048, let url = URLComponents(string: raw), url.scheme == "https",
            let host = url.host, url.user == nil, url.password == nil, url.port == nil,
            url.query == nil, url.fragment == nil else { return false }
      return ["y.gtimg.cn", "qpic.y.qq.com", "qpic.y.gtimg.cn"].contains(host)
        || (host == "y.qq.com" && url.path.hasPrefix("/mediastyle/global/img/cover_"))
    }

    private func read(_ request: [String: Any], in webView: WKWebView) async throws -> [String: Any] {
      try Task.checkCancellation()
      guard active, let page = webView.url, page == url || page == defaultFavoritesURL else {
        throw AccountFailure.webChanged
      }
      var arguments = request
      arguments["expected"] = url.absoluteString
      arguments["defaultFavorites"] = defaultFavoritesURL?.absoluteString ?? ""
      arguments["ownerAvatar"] = identity.avatar
      arguments["ownerKey"] = identity.accountKey
      let id = UUID()
      let read = Read()
      reads[id] = read
      defer { reads[id] = nil }
      let response = try await runQQRequest(arguments, in: webView, read: read, timeout: 20_000_000_000)

      try Task.checkCancellation()
      guard active, let page = webView.url, page == url || page == defaultFavoritesURL else {
        throw AccountFailure.webChanged
      }
      switch response["status"] as? String {
      case "ok": return response
      case "web_changed":
        invalidate()
        throw AccountFailure.webChanged
      case "unsupported": throw AccountFailure.unsupported
      case "forbidden": throw Self.forbidden
      case "not_found": throw AccountFailure(code: "not_found", message: "QQ 音乐官网没有找到此内容")
      case "stream_not_authorized" where request["section"] as? String == "stream": throw Self.streamNotAuthorized
      case "stream_missing" where request["section"] as? String == "stream": throw Self.streamMissing
      case "stream_unsafe" where request["section"] as? String == "stream": throw Self.streamUnsafe
      case "stream_invalid" where request["section"] as? String == "stream": throw Self.streamInvalid
      default: throw Self.unavailable
      }
    }
  }

  private static func safeDisplayName(_ name: String) -> String {
    guard name.range(of: #"\p{L}"#, options: .regularExpression) != nil,
          name.range(of: #"[@＠]|\d{6}|[*＊]{2}"#, options: .regularExpression) == nil else { return "" }
    return name
  }

  private static func runQQRequest(
    _ arguments: [String: Any], in webView: WKWebView, read: Read, timeout: UInt64
  ) async throws -> [String: Any] {
    var arguments = arguments
    if arguments["defaultFavorites"] == nil { arguments["defaultFavorites"] = "" }
    arguments["timeoutMilliseconds"] = Int(timeout / 1_000_000)
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        read.start(continuation, timeout: timeout)
        webView.callAsyncJavaScript(qqAvatarScript + qqRequestScript, arguments: arguments, in: nil, in: .page) {
          switch $0 {
          case .success(let result): read.finish(.success(result as? [String: Any] ?? [:]))
          case .failure: read.finish(.success([:]))
          }
        }
      }
    } onCancel: {
      Task { @MainActor in read.finish(.failure(CancellationError())) }
    }
  }

  private static func snapshot(
    _ webView: WKWebView, site: Site, personalQQ: Bool = false, allowLoading: Bool = false,
    timeout: UInt64 = 3_000_000_000
  ) async throws -> PageSnapshot {
    try Task.checkCancellation()
    let session = session(for: webView)
    session.read?.finish(.success(result(.loading, "已有更新的同步请求")))

    if webView.isLoading && !allowLoading { return PageSnapshot(result(.loading, "官网页面正在加载，请稍后同步")) }
    guard let page = webView.url, site.website.allows(page) else {
      return PageSnapshot(result(.unknown, "当前页面不在\(site.website.title)官网范围内"))
    }
    guard site.canRead(page), !personalQQ || site.isQQPersonal(page) else {
      return PageSnapshot(result(.unknown, "请先在官网完成登录，返回音乐页面后同步"))
    }

    let selected = session.playlist == site.item(page.absoluteString)?.url ? session.playlist : nil
    let read = Read()
    session.read = read
    defer { if session.read === read { session.read = nil } }

    let response = try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        read.start(continuation, timeout: timeout)
        webView.callAsyncJavaScript(
          qqAvatarScript + readerScript,
          arguments: [
            "site": site.rawValue, "expected": page.absoluteString,
            "selectedPlaylist": selected?.absoluteString ?? "",
            "personalQQ": personalQQ,
          ],
          in: nil, in: .defaultClient
        ) { response in
          switch response {
          case .success(let value):
            if let evidence = value as? [String: Any] {
              read.finish(.success(evidence))
            } else {
              read.finish(.success(result(.unknown, "官网没有返回可识别的页面内容")))
            }
          case .failure(let error):
            let terminated = (error as? WKError)?.code == .webContentProcessTerminated
            read.finish(.success(result(.unknown, terminated
              ? "官网页面进程已退出，请重新打开官网后同步"
              : "暂时无法读取官网页面，请重新打开该页面后同步")))
          }
        }
      }
    } onCancel: {
      Task { @MainActor in read.finish(.failure(CancellationError())) }
    }

    try Task.checkCancellation()
    guard session.read === read, webView.url == page, allowLoading || !webView.isLoading else {
      return PageSnapshot(result(.loading, "官网页面已切换，请在当前页面重新同步"))
    }
    if personalQQ, response["library"] as? Bool != true, response["signedOut"] as? Bool != true,
       response["loading"] as? Bool != true {
      return PageSnapshot(result(.unknown, "暂未看到 QQ 音乐本人曲库"))
    }
    return PageSnapshot(snapshot(from: response, site: site, selected: selected), qqEvidence: personalQQ ? response : [:])
  }

  static func open(_ webView: WKWebView, provider: String, destination: String) throws {
    let site = try Site(provider: provider)
    let url = try site.destination(destination)
    if let current = webView.url, current.absoluteString != "about:blank",
       !site.website.allows(current) {
      throw AccountFailure(code: "web_unsafe_page", message: "当前网页会话与该音乐平台不匹配")
    }
    let session = session(for: webView)
    session.read?.finish(.success(result(.loading, "正在打开官网页面")))
    session.read = nil
    let item = site.item(url.absoluteString)
    session.playlist = item?.kind == .playlist ? item?.url : nil
    webView.load(URLRequest(url: url))
  }

  private final class Session {
    var read: Read?
    var playlist: URL?
  }

  private static let sessions = NSMapTable<WKWebView, Session>.weakToStrongObjects()

  private static func session(for webView: WKWebView) -> Session {
    if let session = sessions.object(forKey: webView) { return session }
    let session = Session()
    sessions.setObject(session, forKey: webView)
    return session
  }

  // The WebKit callback may arrive after the deadline or after the caller has cancelled.
  @MainActor
  private final class Read {
    private var continuation: CheckedContinuation<[String: Any], Error>?
    private var timer: Task<Void, Never>?

    func start(_ continuation: CheckedContinuation<[String: Any], Error>, timeout: UInt64) {
      self.continuation = continuation
      timer = Task { [weak self] in
        do {
          try await Task.sleep(nanoseconds: timeout)
          self?.finish(.success(result(.unknown, "读取官网超时，请稍后重新同步")))
        } catch {
          return
        }
      }
    }

    func finish(_ response: Result<[String: Any], Error>) {
      guard let continuation else { return }
      self.continuation = nil
      timer?.cancel()
      timer = nil
      continuation.resume(with: response)
    }
  }

  private enum State: String {
    case signedIn, signedOut, unknown, loading
  }

  private static func result(
    _ state: State, _ message: String, name: String = "",
    playlists: [[String: String]] = [], tracks: [[String: String]] = [], showsFavorites: Bool = false
  ) -> [String: Any] {
    ["state": state.rawValue, "message": message, "name": name, "playlists": playlists, "tracks": tracks,
      "showsFavorites": showsFavorites]
  }

  private static func snapshot(
    from evidence: [String: Any], site: Site, selected: URL?
  ) -> [String: Any] {
    // Some errors originate on the native side and already contain a complete result.
    if let message = evidence["message"] as? String, let rawState = evidence["state"] as? String,
       let state = State(rawValue: rawState), state == .unknown || state == .loading {
      return result(state, message)
    }
    if evidence["loading"] as? Bool == true {
      return result(.loading, "官网页面正在加载，请稍后同步")
    }
    let signedIn = evidence["signedIn"] as? Bool == true
    let signedOut = evidence["signedOut"] as? Bool == true
    if signedIn && signedOut { return result(.unknown, "官网显示的登录状态不一致，请刷新后同步") }
    if signedOut { return result(.signedOut, "请在\(site.website.title)官网登录后同步") }
    guard signedIn else {
      return result(.unknown, "暂未看到\(site.website.title)的登录状态标识，请完成官网登录后同步")
    }

    let library = evidence["library"] as? Bool == true
    let framePlaylist = (evidence["playlistPage"] as? String).flatMap { site.item($0)?.url }
    let selectedPlaylist = selected != nil && selected == framePlaylist
    let playlists = library ? items(evidence["playlists"], site: site, kind: .playlist) : []
    let tracks = library ? items(evidence["libraryTracks"], site: site, kind: .track)
      : selectedPlaylist ? items(evidence["playlistTracks"], site: site, kind: .track) : []
    let showsFavorites = library && evidence["showsFavorites"] as? Bool == true
    let name = evidence["name"] as? String ?? ""
    let message: String
    if !playlists.isEmpty || !tracks.isEmpty {
      message = "已读取当前官网页面显示的曲库条目"
    } else if selectedPlaylist {
      message = "该歌单页面没有显示可读取的曲目，请等待曲目列表加载后同步"
    } else if library {
      message = "当前个人曲库页面没有显示可读取的歌单或曲目"
    } else if site == .kugou {
      message = "已登录，酷狗官网当前未显示个人曲库，请从官网的个人账号入口查看"
    } else {
      message = "已登录，请在官网打开个人曲库后同步"
    }
    return result(.signedIn, message, name: name, playlists: playlists, tracks: tracks, showsFavorites: showsFavorites)
  }

  private static func items(_ value: Any?, site: Site, kind: Item.Kind) -> [[String: String]] {
    guard let rows = value as? [[String: String]] else { return [] }
    var seen = Set<URL>()
    return rows.prefix(100).compactMap { row in
      guard let href = row["href"], let item = site.item(href), item.kind == kind,
            let name = row["name"], !name.isEmpty, seen.insert(item.url).inserted else { return nil }
      return ["id": item.url.absoluteString, "name": name, "subtitle": row["subtitle"] ?? ""]
    }
  }

  struct Item {
    enum Kind { case playlist, track }
    let kind: Kind
    let url: URL
  }

  enum Site: String {
    case netease, qq, kugou, apple

    private static let qqCallbackFile = "wx_redirect.html"

    init(provider: String) throws {
      guard let site = Self(rawValue: provider) else { throw AccountFailure.unsupported }
      self = site
    }

    var website: AccountWebsite {
      // All four cases are registered website providers in AccountPolicy.
      AccountProvider(rawValue: rawValue)!.website!
    }

    private var libraryPath: String {
      switch self {
      case .netease: return "/#/my"
      case .qq: return "/n/ryqq_v2/profile"
      case .kugou: return "/newuc/user/uc/type=edit"
      case .apple: return "/library/recently-added"
      }
    }

    func destination(_ destination: String) throws -> URL {
      switch destination {
      case "library": return URL(string: "https://\(website.host)\(libraryPath)")!
      case "login":
        switch self {
        case .netease: return URL(string: "https://\(website.host)/#/login")!
        case .qq: return try qqLoginURL()
        case .kugou, .apple: return website.entryURL
        }
      default:
        guard let item = item(destination) else {
          throw AccountFailure(code: "web_unsafe_destination", message: "该链接不是此平台支持的官方歌单或单曲")
        }
        return item.url
      }
    }

    func canRead(_ url: URL) -> Bool {
      guard website.allows(url), let host = url.host?.lowercased() else { return false }
      if self == .qq && url.path.split(separator: "/").last?.lowercased() == Self.qqCallbackFile { return false }
      return host == website.host || (self == .kugou && host == "kugou.com")
    }

    func isQQCallback(_ url: URL) -> Bool {
      self == .qq && website.allows(url) && url.host?.lowercased() == website.host
        && url.path == "/portal/\(Self.qqCallbackFile)"
    }

    func isQQPersonal(_ url: URL) -> Bool {
      guard self == .qq, canRead(url), let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.percentEncodedQuery == nil, parts.percentEncodedFragment == nil else { return false }
      return groups(parts.percentEncodedPath, "^/n/ryqq(?:_v2)?/profile(?:/(?:create|like/(?:song|playlist)))?/?$") != nil
    }

    func defaultQQFavorites(from url: URL) -> URL? {
      guard isQQPersonal(url), url.lastPathComponent == "profile" else { return nil }
      return url.appendingPathComponent("like").appendingPathComponent("song")
    }

    private func qqLoginURL() throws -> URL {
      // Encode each embedded URL as a query value. Foundation's default query
      // encoding leaves delimiters such as '?' and '=' intact.
      let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
      let library = "https://\(website.host)\(libraryPath)"
      guard let encodedLibrary = library.addingPercentEncoding(withAllowedCharacters: unreserved) else {
        throw AccountFailure.webNavigateFailed
      }

      var callback = URLComponents()
      callback.scheme = "https"
      callback.host = website.host
      callback.path = "/portal/\(Self.qqCallbackFile)"
      callback.percentEncodedQueryItems = [
        URLQueryItem(name: "login_type", value: "1"),
        URLQueryItem(name: "surl", value: encodedLibrary),
      ]
      guard let encodedCallback = callback.url?.absoluteString.addingPercentEncoding(withAllowedCharacters: unreserved) else {
        throw AccountFailure.webNavigateFailed
      }

      var authorization = URLComponents()
      authorization.scheme = "https"
      authorization.host = "graph.qq.com"
      authorization.path = "/oauth2.0/authorize"
      authorization.percentEncodedQueryItems = [
        URLQueryItem(name: "client_id", value: "100497308"),
        URLQueryItem(name: "response_type", value: "code"),
        URLQueryItem(name: "scope", value: "get_user_info"),
        URLQueryItem(name: "display", value: "pc"),
        URLQueryItem(name: "state", value: UUID().uuidString),
        URLQueryItem(name: "redirect_uri", value: encodedCallback),
      ]
      guard let url = authorization.url else { throw AccountFailure.webNavigateFailed }
      return url
    }

    func item(_ raw: String) -> Item? {
      guard raw.utf8.count <= 2048,
            !raw.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0)
              || CharacterSet.controlCharacters.contains($0) || $0 == "\\" }),
            let parts = URLComponents(string: raw),
            parts.percentEncodedHost?.lowercased() == website.host
              || (self == .kugou && parts.percentEncodedHost?.lowercased() == "kugou.com")
              || (self == .netease && parts.percentEncodedHost?.lowercased() == "y.music.163.com"),
            let original = parts.url, website.allows(original) else { return nil }
      switch self {
      case .netease: return neteaseItem(parts)
      case .qq: return qqItem(parts)
      case .kugou: return kugouItem(parts)
      case .apple: return appleItem(parts)
      }
    }

    private func neteaseItem(_ parts: URLComponents) -> Item? {
      var route = parts
      if let fragment = parts.percentEncodedFragment, fragment.hasPrefix("/") {
        guard (parts.percentEncodedPath.isEmpty || parts.percentEncodedPath == "/"),
              !fragment.hasPrefix("//"),
              let hashRoute = URLComponents(string: fragment) else { return nil }
        route = hashRoute
      }
      let path = route.percentEncodedPath
      let kind: Item.Kind
      switch path {
      case "/playlist", "/m/playlist", "/my/m/playlist": kind = .playlist
      case "/song", "/m/song": kind = .track
      default: return nil
      }
      guard let id = queryValue("id", in: route), isNumber(id) else { return nil }
      return makeItem(kind, kind == .playlist ? "/#/playlist?id=\(id)" : "/#/song?id=\(id)")
    }

    private func qqItem(_ parts: URLComponents) -> Item? {
      let path = parts.percentEncodedPath
      if let match = groups(path, "^/n/ryqq(?:_v2)?/(playlist|songDetail)/([A-Za-z0-9]{1,32})/?$") {
        guard match[0] != "playlist" || isNumber(match[1]) else { return nil }
        return makeItem(match[0] == "playlist" ? .playlist : .track, "/n/ryqq_v2/\(match[0])/\(match[1])")
      }
      if let match = groups(path, "^/n/yqq/(playlist|song)/([A-Za-z0-9]{1,32})\\.html$") {
        guard match[0] != "playlist" || isNumber(match[1]) else { return nil }
        return makeItem(match[0] == "playlist" ? .playlist : .track,
          "/n/ryqq_v2/\(match[0] == "song" ? "songDetail" : "playlist")/\(match[1])")
      }
      return nil
    }

    private func kugouItem(_ parts: URLComponents) -> Item? {
      let path = parts.percentEncodedPath
      if let match = groups(path, "^/songlist/(gcid_[a-z0-9]{1,48})/?$") {
        return makeItem(.playlist, "/songlist/\(match[0])/")
      }
      if let match = groups(path, "^/mixsong/([a-z0-9]{1,32})\\.html$") {
        return makeItem(.track, "/mixsong/\(match[0]).html")
      }
      return nil
    }

    private func appleItem(_ parts: URLComponents) -> Item? {
      let path = parts.percentEncodedPath
      if let match = groups(path, "^/library/playlist/(p\\.[A-Za-z0-9_-]{1,96})/?$") {
        return makeItem(.playlist, "/library/playlist/\(match[0])")
      }
      if let match = groups(path, "^/([a-z]{2})/(playlist|song|album)/(?:([^/]+)/)?([A-Za-z0-9._-]{1,96})/?$") {
        let region = match[0], resource = match[1], slug = match[2], id = match[3]
        if !slug.isEmpty {
          guard let decoded = slug.removingPercentEncoding,
                groups(decoded, "^[\\p{L}\\p{M}\\p{N}._~!'(),-]{1,240}$") != nil,
                decoded != ".", decoded != ".." else { return nil }
        }
        switch resource {
        case "playlist":
          guard groups(id, "^pl\\.[A-Za-z0-9_-]{1,90}$") != nil else { return nil }
          return makeItem(.playlist, "/\(region)/playlist/\(id)")
        case "song":
          guard isNumber(id) else { return nil }
          return makeItem(.track, "/\(region)/song/\(id)")
        default:
          guard isNumber(id), let song = queryValue("i", in: parts), isNumber(song) else { return nil }
          return makeItem(.track, "/\(region)/song/\(song)")
        }
      }
      return nil
    }

    private func makeItem(_ kind: Item.Kind, _ route: String) -> Item? {
      guard let url = URL(string: "https://\(website.host)\(route)") else { return nil }
      return Item(kind: kind, url: url)
    }

    private func queryValue(_ key: String, in route: URLComponents) -> String? {
      let matches = route.queryItems?.filter { $0.name.lowercased() == key } ?? []
      return matches.count == 1 && matches[0].name == key ? matches[0].value : nil
    }

    private func isNumber(_ value: String) -> Bool {
      groups(value, "^[1-9][0-9]{0,19}$") != nil
    }

    private func groups(_ value: String, _ pattern: String) -> [String]? {
      guard let expression = try? NSRegularExpression(pattern: pattern),
            let match = expression.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
            match.range.length == value.utf16.count else { return nil }
      return (1..<match.numberOfRanges).map { index in
        Range(match.range(at: index), in: value).map { String(value[$0]) } ?? ""
      }
    }
  }

  private static let qqAvatarScript = #"""
  function qqAvatarKey(raw, base) {
    try {
      const url = new URL(raw || "", base);
      if (!["https:", "http:"].includes(url.protocol) || url.username || url.password || url.port
          || !/^(?:thirdqq|qq?|q[1-4])\.qlogo\.cn$/.test(url.hostname)) return "";
      const group = url.searchParams.get("b");
      const key = url.searchParams.get("k");
      const user = url.pathname === "/headimg_dl" ? url.searchParams.get("dst_uin")
        : url.pathname === "/g" && group === "qq" ? url.searchParams.get("nk") : "";
      if (/^[1-9][0-9]{0,19}$/.test(user)) return "qq:" + user;
      if (url.pathname === "/g" && /^(?:oidb|sdk)$/.test(group) && /^[A-Za-z0-9_-]{8,128}$/.test(key)) {
        return "avatar:" + key;
      }
    } catch {}
    return "";
  }

  """#

  // Use the request client already loaded by the QQ website. It supplies its own
  // authenticated transport. Only sanitized operation results cross the bridge.
  private static let qqRequestScript = #"""
  const origin = "https://y.qq.com";
  const deadline = performance.now() + timeoutMilliseconds;
  const mid = /^[A-Za-z0-9]{1,32}$/;
  const positive = /^[1-9][0-9]{0,19}$/;
  const label = raw => typeof raw === "string"
    ? raw.replace(/[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]/g, " ")
      .replace(/\s+/g, " ").trim().slice(0, 160).replace(/[\ud800-\udbff]$/, "") : "";
  const shanghaiDay = date => new Intl.DateTimeFormat("en-CA", {
    timeZone: "Asia/Shanghai", year: "numeric", month: "numeric", day: "numeric",
  }).format(date);

  function fail(status = "unavailable") { throw status; }

  function natural(raw) {
    if (typeof raw !== "number" && !(typeof raw === "string" && /^\d+$/.test(raw))) return null;
    const value = Number(raw);
    return Number.isSafeInteger(value) && value >= 0 ? value : null;
  }

  function identifier(raw) {
    if (typeof raw !== "string" && !Number.isSafeInteger(raw)) return "";
    const id = String(raw);
    return positive.test(id) ? id : "";
  }

  function checkedPage() {
    if (location.origin !== origin || ![expected, defaultFavorites].includes(location.href)) fail("web_changed");
    if (performance.now() >= deadline) fail();
    const profile = document.querySelector(".mod_profile");
    const avatar = qqAvatarKey(profile?.querySelector("img.profile__cover, .profile__cover img")
      ?.getAttribute("src"), expected);
    if (ownerKey && ownerAvatar && avatar && avatar !== ownerAvatar) fail("web_changed");
  }

  function websiteClient() {
    const queue = window.webpackJsonp;
    if (!Array.isArray(queue) || queue.push === Array.prototype.push) fail("unsupported");
    // QQ's current web build uses Webpack 4. Find the initialized request module
    // by its transport signature so a module number change alone is harmless.
    let runtime;
    const token = "xlmusic_" + crypto.getRandomValues(new Uint32Array(2)).join("_");
    const entry = [[], { [token]: (_, __, require) => { runtime = require; } }, [[token]]];
    try {
      queue.push(entry);
    } finally {
      const index = queue.indexOf(entry);
      if (index !== -1) queue.splice(index, 1);
      if (runtime?.m) delete runtime.m[token];
      if (runtime?.c) delete runtime.c[token];
    }
    if (runtime?.p !== "/ryqq/" || !runtime.m || !runtime.c) fail("unsupported");
    for (const id of Object.keys(runtime.c)) {
      const client = runtime.c[id]?.exports;
      if (typeof client?.c !== "function" || typeof client.j !== "function" || typeof runtime.m[id] !== "function") continue;
      const source = Function.prototype.toString.call(runtime.m[id]);
      if (!source.includes("//u.y.qq.com/cgi-bin/musicu.fcg") || !source.includes("withCredentials")) continue;
      const rpc = client.j();
      if (typeof rpc?.request === "function") return { legacy: client.c, rpc, getUin: client.k?.getUin, isLogin: client.k?.isLogin };
    }
    fail("unsupported");
  }

  function checkCode(value) {
    const code = typeof value === "number" || typeof value === "string" && /^-?\d+$/.test(value) ? Number(value) : NaN;
    switch (code) {
    case 0: return;
    case 1000: fail(section === "verify" && !ownerKey ? "not_signed_in" : "web_changed"); break;
    case 301: case 401: case -1000: fail(section === "verify" && !ownerKey ? "expired" : "web_changed"); break;
    case 403: case 4000: case 104003: fail("forbidden"); break;
    case 404: case 10004: fail("not_found"); break;
    default: fail();
    }
  }

  const record = value => value && typeof value === "object" && !Array.isArray(value);

  function payload(reply, profile = false, check = checkCode, invalid = "unavailable") {
    if (profile && record(reply) && reply.code == null) fail("missing_fields");
    check(reply?.code);
    if (reply.subcode != null) check(reply.subcode);
    const outer = reply.data;
    const nested = profile && record(outer?.data) ? outer.data : null;
    for (const layer of [outer, nested]) {
      for (const code of [layer?.code, layer?.subcode]) if (code != null) check(code);
    }
    if (!record(outer)) fail(profile ? "missing_fields" : invalid);
    return nested ? { ...outer, ...nested } : outer;
  }

  async function legacy(client, path, data, profile = false) {
    checkedPage();
    const reply = await client.legacy({
      url: "https://c.y.qq.com" + path, type: "GET", format: "json", data, time: 5000,
    });
    return payload(reply, profile);
  }

  async function rpc(client, module, method, param, profile = false) {
    checkedPage();
    const request = client.rpc.request([{ module, method, param }]);
    let timer;
    const timeout = profile && new Promise((_, reject) => { timer = setTimeout(() => reject("unavailable"), 4500); });
    const replies = await (timeout ? Promise.race([request, timeout]).finally(() => clearTimeout(timer)) : request);
    const reply = replies?.[0];
    const data = payload(reply, profile);
    if (module === "music.srfDissInfo.aiDissInfo" && data.total_song_num == null) {
      return { ...data, total_song_num: reply.total_song_num };
    }
    return data;
  }

  const encryptedID = raw => typeof raw === "string" && /^(?!\d+$)[A-Za-z0-9_+=/-]{12,128}$/.test(raw) ? raw : "";
  const accountNumber = raw => {
    const id = identifier(raw);
    return id && Number(id) > 10000 ? id : "";
  };

  function profileFields(data, owner) {
    if (!record(owner)) fail("missing_fields");
    if ([false, 0, "0"].includes(owner.ishost ?? data.ishost)) fail("web_changed");
    const avatar = qqAvatarKey(owner.headpic ?? owner.headPic ?? owner.headurl ?? owner.avatarUrl ?? owner.avatar, expected);
    const avatarUin = avatar.startsWith("qq:") ? accountNumber(avatar.slice(3)) : "";
    const uin = accountNumber(owner.uin) || accountNumber(data.uin) || avatarUin;
    if (avatarUin && uin !== avatarUin) fail("web_changed");
    const encrypted = [owner.encrypt_uin, owner.encryptUin, data.encrypt_uin, owner.uin].map(encryptedID).find(Boolean) || "";
    const name = [owner.nick, owner.nickname, owner.nickName, owner.name].map(label).find(Boolean) || "";
    return { avatar, uin, encrypted, name };
  }

  async function loginProfile(client) {
    const data = await rpc(client, "music.UserInfo.userInfoServer", "GetLoginUserInfo", {}, true);
    return profileFields(data, data.info ?? data.userInfo ?? data.userinfo ?? data.creator);
  }

  async function homeProfile(client, sessionUin) {
    const common = { cid: 205360838, userid: 0, reqfrom: 1, reqtype: 0 };
    const path = "/rsc/fcgi-bin/fcg_get_profile_homepage.fcg";
    const data = await legacy(client, path, { ...common, ct: 24, hostUin: 0, loginUin: sessionUin || 0, needNewCode: 0 }, true);
    const owner = profileFields(data, data.creator);
    // On the self route QQ can return only encrypt_uin and a generic portrait.
    // Bind that response to the site's own account or its explicit owner flag.
    if (!sessionUin && !owner.uin && ![true, 1, "1"].includes(data.creator.ishost ?? data.ishost)) fail("missing_fields");
    if (!owner.uin && !owner.encrypted) fail("missing_fields");
    return { ...owner, myMusic: data.mymusic };
  }

  function profileError(error) {
    const code = error?.code ?? error?.xhr?.status;
    if (code != null) {
      try { checkCode(code); } catch (status) { error = status; }
    }
    if (["web_changed", "expired", "forbidden"].includes(error)) fail(error);
    return ["not_signed_in", "missing_fields"].includes(error) ? error : "unavailable";
  }

  async function selfProfile(client, needsFavorites = false) {
    checkedPage();
    const sessionUin = accountNumber(client.getUin?.());
    let login, home, loginStatus, homeStatus;
    try {
      login = await loginProfile(client);
      if (!login.name || !login.uin && !login.encrypted && !sessionUin) loginStatus = "missing_fields";
    } catch (error) {
      loginStatus = profileError(error);
    }
    if (!login || loginStatus || needsFavorites || ownerKey.startsWith("e:") && !login.encrypted
        || ownerAvatar && login.avatar !== ownerAvatar) {
      try { home = await homeProfile(client, sessionUin); } catch (error) { homeStatus = profileError(error); }
    }
    if (sessionUin !== accountNumber(client.getUin?.())) fail("web_changed");
    const uins = [sessionUin, login?.uin, home?.uin].filter(Boolean);
    if (new Set(uins).size > 1 || login?.encrypted && home?.encrypted && login.encrypted !== home.encrypted) fail("web_changed");
    const uin = uins[0] || "";
    const encrypted = home?.encrypted || login?.encrypted || "";
    const name = home?.name || login?.name || "";
    if (!name || !uin && !encrypted || needsFavorites && !Array.isArray(home?.myMusic)) {
      if (needsFavorites && homeStatus) fail(homeStatus);
      const statuses = [loginStatus, homeStatus];
      if (statuses.includes("missing_fields") || home || login) fail("missing_fields");
      fail(statuses.includes("not_signed_in") ? "not_signed_in" : "unavailable");
    }
    const avatars = [home?.avatar, login?.avatar, uin && "qq:" + uin].filter(Boolean);
    const avatar = avatars.includes(ownerAvatar) ? ownerAvatar : (home?.avatar || login?.avatar || "");
    if (ownerAvatar && avatar && avatar !== ownerAvatar && avatar.split(":", 1)[0] === ownerAvatar.split(":", 1)[0]) {
      fail(section === "verify" && !ownerKey ? "not_signed_in" : "web_changed");
    }
    // Recheck the identifier used at sign-in even if the site now returns both formats.
    const kind = ownerKey.startsWith("e:") || !ownerKey && !uin ? "e:" : "u:";
    const account = kind === "e:" ? encrypted : uin;
    if (!account) fail("missing_fields");
    const bytes = new TextEncoder().encode(kind + account);
    const digest = await crypto.subtle.digest("SHA-256", bytes);
    const key = kind + Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, "0")).join("");
    if (ownerKey && key !== ownerKey) fail("web_changed");
    return { avatar, name, uin, encrypted, key, myMusic: home?.myMusic };
  }

  function cover(raw) {
    try {
      const url = new URL(raw || "", origin);
      if (url.protocol !== "https:" || url.username || url.password || url.port || url.hash
          || !["y.gtimg.cn", "qpic.y.qq.com", "qpic.y.gtimg.cn"].includes(url.hostname)) return "";
      url.search = "";
      return url.href;
    } catch { return ""; }
  }

  function playlist(row, created) {
    const id = identifier(row.tid ?? row.dissid ?? row.diss_id ?? row.id);
    const dir = natural(row.dirid ?? row.dirId);
    // QQ's built-in likes, purchased and uploaded directories are separate
    // features. They occupy server rows but are not user-created playlists.
    if (created && dir != null && dir >= 201 && dir <= 209) return null;
    const name = label(row.dissname ?? row.diss_name ?? row.dirName ?? row.title ?? row.name);
    if (!id || !name) fail();
    const count = natural(row.songnum ?? row.song_cnt ?? row.song_num ?? row.songNum);
    const item = { id: origin + "/n/ryqq_v2/playlist/" + id, name, subtitle: count == null ? "" : count + " 首歌曲" };
    const image = cover(row.imgurl ?? row.logo ?? row.pic ?? row.diss_cover ?? row.picUrl);
    if (image) item.coverUrl = image;
    return item;
  }

  function song(row) {
    const track = row.musicData ?? row.track ?? row.songInfo ?? row;
    const id = track.mid ?? track.songmid ?? identifier(track.id ?? track.songid);
    const name = label(track.title ?? track.name ?? track.songname);
    if (typeof id !== "string" || !mid.test(id) || !name) fail();
    const subtitle = label((track.singer ?? []).map(singer => label(singer.title ?? singer.name)).filter(Boolean).join(" / "));
    const item = { id: origin + "/n/ryqq_v2/songDetail/" + id, name, subtitle };
    const albumName = label(track.album?.name ?? track.album?.title ?? track.albumname);
    if (albumName) item.album = albumName;
    const seconds = natural(track.interval);
    if (seconds > 0 && seconds <= 2147483) item.durationMs = String(seconds * 1000);
    const album = track.album?.mid ?? track.albummid ?? track.albumMid;
    if (typeof album === "string" && mid.test(album)) {
      item.coverUrl = "https://y.gtimg.cn/music/photo_new/T002R300x300M000" + album + ".jpg";
    }
    return item;
  }

  function page(rows, total, start, size, extra = 0) {
    if (!Array.isArray(rows) || total == null || rows.length > size + extra) fail();
    const slice = rows.slice(0, size);
    if (slice.length > Math.max(0, total - start) || (!slice.length && start < total)) fail();
    return slice;
  }

  async function diss(client, id, own = false) {
    const number = natural(id);
    if (!number) fail("unsupported");
    const data = await rpc(client, "music.srfDissInfo.aiDissInfo", "uniform_get_Dissinfo", {
      disstid: number, userinfo: 1, tag: 1, orderlist: 1, onlysonglist: 0, enc_host_uin: "",
      song_begin: offset, song_num: limit, ...(own ? { ctx: 1 } : {}),
    });
    const info = data.dirinfo;
    if (!info || identifier(info.id ?? info.dissid ?? info.tid) !== id) fail();
    const isOwner = natural(info.owndir) === 1 || info.owndir === true;
    if ((own || natural(info.dir_show) === 2) && !isOwner) fail("forbidden");
    const total = natural(data.total_song_num ?? info.songnum);
    const rows = page(data.songlist, total, offset, limit);
    const next = offset + rows.length;
    return { items: rows.map(song), ...(next < total ? { nextOffset: next } : {}) };
  }

  async function playlists(client, profile) {
    const uin = profile.uin || profile.encrypted;
    const created = (start, size) => legacy(client, "/rsc/fcgi-bin/fcg_user_created_diss", {
      hostuin: uin, sin: start, size,
    });
    const first = await created(0, offset === 0 ? limit + 1 : 1);
    const total = natural(first.totoal ?? first.total);
    if (total == null || !Array.isArray(first.disslist)) fail();
    let raw = [];
    if (offset < total) {
      const response = offset === 0 ? first : await created(offset, limit + 1);
      if (natural(response.totoal ?? response.total) !== total) fail();
      if (response.encrypt_uin && profile.encrypted && response.encrypt_uin !== profile.encrypted) fail("web_changed");
      raw = page(response.disslist, total, offset, limit, 1);
      const next = offset + raw.length;
      if (next < total) return { items: raw.map(row => playlist(row, true)).filter(Boolean), nextOffset: next };
    }
    const start = Math.max(offset - total, 0);
    const remaining = limit - raw.length;
    // Probe at the merge boundary if the created page filled the request.
    const size = Math.max(remaining, 1);
    const saved = await legacy(client, "/fav/fcgi-bin/fcg_get_profile_order_asset.fcg", {
      ct: 20, cid: 205360956, userid: uin, reqtype: 3, sin: start, ein: start + size,
    });
    const savedTotal = natural(saved.totaldiss);
    const bookmarks = page(saved.cdlist, savedTotal, start, size, 1);
    const appended = bookmarks.slice(0, remaining);
    const next = total + start + appended.length;
    return { items: raw.map(row => playlist(row, true)).filter(Boolean).concat(appended.map(row => playlist(row, false))),
      ...(start + appended.length < savedTotal ? { nextOffset: next } : {}) };
  }

  async function favorites(client, profile) {
    if (!Array.isArray(profile.myMusic)) fail();
    const likes = profile.myMusic.filter(entry => natural(entry.type) === 1);
    if (likes.length !== 1) fail();
    const id = identifier(likes[0].id);
    if (!id && natural(likes[0].num0) === 0) return { items: [] };
    if (!id) fail();
    return diss(client, id, true);
  }

  async function daily(client) {
    const today = shanghaiDay(Date.now());
    const feed = await rpc(client, "music.recommend.RecommendFeed", "get_recommend_feed", {
      direction: 0, page: 1, v_cache: [], v_uniq: [], s_num: 0,
    });
    checkCode(feed.retcode);
    if (!Array.isArray(feed.v_shelf)) fail();
    const cards = feed.v_shelf.flatMap(shelf => shelf.v_niche)
      .flatMap(niche => niche?.v_card).filter(card => natural(card?.subtype) === 510);
    if (cards.length !== 1) fail("unsupported");
    const id = identifier(cards[0].id);
    const time = natural(cards[0].time);
    if (!id || !time || time > 9999999999 || shanghaiDay(time * 1000) !== today) fail();
    const results = await diss(client, id);
    if (shanghaiDay(Date.now()) !== today || !results.items.length && offset === 0) fail();
    return results;
  }

  function checkStreamCode(value) {
    const code = typeof value === "number" || typeof value === "string" && /^-?\d+$/.test(value) ? Number(value) : NaN;
    if (!Number.isSafeInteger(code)) fail("stream_invalid");
    // QQ returns 104003 with empty purl and no purchase requirement in public samples.
    if (code === 104003) fail("stream_missing");
    checkCode(code);
  }

  function checkStreamSession(client, profile) {
    const current = accountNumber(client.getUin?.());
    if (client.isLogin?.() === false || current && current !== profile.uin) fail("web_changed");
  }

  async function streamRPC(client, profile, requests) {
    checkedPage();
    checkStreamSession(client, profile);
    let replies;
    try {
      replies = await client.rpc.request(requests);
    } catch (error) {
      if (error?.code != null) checkStreamCode(error.code);
      throw error;
    }
    checkStreamSession(client, profile);
    if (!Array.isArray(replies)) fail("stream_invalid");
    return replies;
  }

  const streamPayload = reply => payload(reply, false, checkStreamCode, "stream_invalid");

  async function stream(client, profile) {
    if (!profile.uin) fail("stream_missing");
    const numeric = positive.test(itemID);
    const number = numeric ? natural(itemID) : null;
    if (numeric && !number) fail("unsupported");
    const [detail] = await streamRPC(client, profile, [{ module: "music.pf_song_detail_svr", method: "get_song_detail_yqq",
      param: numeric ? { song_id: number } : { song_mid: itemID },
    }]);
    const data = streamPayload(detail);
    const track = data.track_info;
    if (!record(track) || typeof track.mid !== "string" || !mid.test(track.mid)
        || (numeric ? identifier(track.id) !== itemID : track.mid !== itemID)) fail("stream_invalid");
    const songType = natural(track.type ?? 0);
    if (songType == null || songType > 2147483647) fail("stream_invalid");
    const media = track.file?.media_mid ?? track.file?.strMediaMid;
    if (media == null || media === "") fail("stream_missing");
    if (typeof media !== "string" || !mid.test(media)) fail("stream_invalid");
    // The standard grant resolves availability for this session, including sparse size metadata.
    const standard = "M500" + media + ".mp3";
    const doubled = "M500" + media + media + ".mp3";
    const filenames = [standard, doubled];
    const guid = String(1000000000 + crypto.getRandomValues(new Uint32Array(1))[0]);
    const [authorization, dispatch] = await streamRPC(client, profile, [
      { module: "vkey.GetVkeyServer", method: "CgiGetVkey", param: {
        guid, songmid: [track.mid], songtype: [songType], uin: profile.uin, loginflag: 1, platform: "20", filename: [standard],
      } },
      { module: "CDN.SrfCdnDispatchServer", method: "GetCdnDispatch", param: { guid, calltype: 0, userip: "" } },
    ]);
    const grant = streamPayload(authorization);
    if (grant.retcode != null) checkStreamCode(grant.retcode);
    if (!Array.isArray(grant.midurlinfo) || grant.midurlinfo.length > 1) fail("stream_invalid");
    if (!grant.midurlinfo.length) fail("stream_missing");
    const item = grant.midurlinfo[0];
    if (!record(item) || item.songmid !== track.mid) fail("stream_invalid");
    const set = value => value === true || natural(value) === 1;
    if (set(item.pneedbuy) || set(item.is_try) || set(item.isTry) || set(item.preview)) fail("stream_not_authorized");
    checkStreamCode(item.result);
    const subcode = natural(item.subcode ?? 0);
    if (subcode !== 1) checkStreamCode(item.subcode ?? 0);
    if (set(item.drm) || item.encrypt_key || item.ekey) fail("stream_unsafe");
    if (item.purl == null || item.purl === "") fail("stream_missing");
    if (typeof item.purl !== "string") fail("stream_invalid");
    if (item.purl === item.opi30surl) fail("stream_not_authorized");
    if (item.purl.length > 4096 || /[\x00-\x20\x7f]/.test(item.purl)) fail("stream_unsafe");
    const hosts = ["dl", "isure", "isure6", "ws"].map(name => name + ".stream.qqmusic.qq.com");
    const match = /^(?:https:\/\/([a-z0-9.]+)(?::443)?\/|\/?)([A-Za-z0-9.]+)\?([^#]+)$/.exec(item.purl);
    if (!match || !/^M500[A-Za-z0-9]{1,64}\.mp3$/.test(match[2])) fail("stream_unsafe");
    // A doubled filename can be echoed while QQ authorizes the single-media path with subcode 1.
    if (!filenames.includes(match[2]) || subcode === 1 && match[2] !== standard
        || item.filename != null && item.filename !== "" && !filenames.includes(item.filename)) fail("stream_invalid");
    const query = new Map();
    for (const field of match[3].split("&")) {
      const part = /^(vkey|guid|uin|fromtag|sdtfrom|platform|src)=(.*)$/.exec(field);
      if (!part || query.has(part[1])) fail("stream_unsafe");
      const [_, name, value] = part;
      const valid = name === "src" ? /^M500[A-Za-z0-9]{14}\.mp3$/.test(value)
        : value === "" ? name === "uin" : /^[A-Za-z0-9_-]+$/.test(value);
      if (!valid) fail("stream_unsafe");
      query.set(name, value);
    }
    if (!query.has("vkey") || item.vkey != null && query.get("vkey") !== item.vkey
        || query.has("guid") && query.get("guid") !== guid
        || query.has("uin") && !["", "0", profile.uin].includes(query.get("uin"))) fail("stream_invalid");
    const cdnHost = roots => Array.isArray(roots) ? roots.map(root => {
      const parsed = typeof root === "string" && root === root.trim()
        && /^(https?:)?\/\/([a-z0-9.]+)(:443)?\/?$/.exec(root);
      return parsed && (!parsed[3] || parsed[1] === "https:") ? parsed[2] : undefined;
    }).find(host => hosts.includes(host)) : undefined;
    const cdn = dispatch?.data;
    const dispatched = [dispatch?.code, dispatch?.subcode ?? 0, cdn?.code ?? 0, cdn?.subcode ?? 0, cdn?.retcode ?? 0]
      .every(code => natural(code) === 0);
    const host = match[1] ?? cdnHost(grant.sip) ?? (dispatched ? cdnHost(cdn?.sip) : undefined);
    // Upgrade only an exact official root supplied for this grant or its dispatch request.
    if (!hosts.includes(host)) fail("stream_unsafe");
    return { url: "https://" + host + "/" + match[2] + "?" + match[3] };
  }

  try {
    checkedPage();
    const client = websiteClient();
    const writingFavorite = section === "favoriteAdd" || section === "favoriteRemove";
    const profile = await selfProfile(client, section === "favorites" || writingFavorite);
    checkedPage();
    if (section === "verify") {
      return { status: "ok", qqAvatar: profile.avatar, qqProfileName: profile.name, qqAccountKey: profile.key };
    }
    let result;
    switch (section) {
    case "favorites": result = await favorites(client, profile); break;
    case "playlists": result = await playlists(client, profile); break;
    case "tracks": result = await diss(client, itemID); break;
    case "daily": result = await daily(client); break;
    case "stream": result = await stream(client, profile); break;
    case "favoriteAdd":
    case "favoriteRemove": {
      if (!mid.test(itemID)) fail();
      const numeric = positive.test(itemID);
      const details = await rpc(client, "music.pf_song_detail_svr", "get_song_detail_yqq",
        numeric ? { song_id: Number(itemID) } : { song_mid: itemID });
      const track = details.track_info;
      const id = natural(track?.id);
      if (!id || natural(track.type ?? 0) !== 0 ||
          (numeric ? String(id) !== itemID : track.mid !== itemID)) fail();
      if (!profile.uin) fail("missing_fields");
      const directories = await rpc(client, "music.musicasset.PlaylistBaseRead", "GetPlaylistByUin",
        { uin: profile.uin, bWithoutStatus: false });
      if (!Array.isArray(directories.v_playlist)) fail();
      const contentIDs = (profile.myMusic ?? []).filter(entry => natural(entry.type) === 1).map(entry => identifier(entry.id));
      const dir = row => natural(row.dirId ?? row.dirid);
      const matching = new Set(directories.v_playlist.filter(row =>
        dir(row) === 201 || (contentIDs.length === 1 && contentIDs[0] && identifier(row.tid) === contentIDs[0])
      ).map(dir).filter(id => id > 0));
      if (matching.size !== 1) fail("not_found");
      const beforeWrite = await selfProfile(client);
      checkedPage();
      if (beforeWrite.key !== profile.key) fail("web_changed");
      const [written] = await client.rpc.request([{
        module: "music.musicasset.PlaylistDetailWrite",
        method: section === "favoriteAdd" ? "AddSonglist" : "DelSonglist",
        param: { dirId: [...matching][0], v_songInfo: [{ songId: id, songType: 0 }] },
      }]);
      checkCode(written?.code);
      for (const code of [written.subcode, written.data?.code, written.data?.subcode, written.data?.retCode]) {
        if (code != null) checkCode(code);
      }
      result = {};
      break;
    }
    default: fail("unsupported");
    }
    const latest = await selfProfile(client);
    checkedPage();
    if (latest.key !== profile.key || latest.avatar && profile.avatar && latest.avatar !== profile.avatar) {
      fail("web_changed");
    }
    return { status: "ok", ...result };
  } catch (error) {
    const status = typeof error === "string" && ["not_signed_in", "web_changed", "unsupported", "forbidden", "not_found", "expired", "missing_fields",
      "stream_not_authorized", "stream_missing", "stream_unsafe", "stream_invalid"].includes(error)
      ? error : [301, 401, -1000, 1000].includes(Number(error?.code)) ? "web_changed" : "unavailable";
    return { status };
  }
  """#

  // This is a one-shot DOM read in the client world. The script has no page callbacks or global state.
  private static let readerScript = #"""
  if (location.href !== expected) return { loading: true };

  const deadline = performance.now() + 200;
  const skip = "input, textarea, select, option, script, style, template, noscript, svg, iframe";
  const signInText = /^(?:登录|立即登录|请登录|去登录|登入|登錄|登入帳號|sign in|log in)$/i;
  const signOutText = /^(?:退出|退出登录|退出登入|登出|登出帳號|sign out|log out)$/i;
  const number = /^[1-9][0-9]{0,19}$/;

  function visible(element) {
    const bounds = element.getBoundingClientRect();
    if (bounds.width <= 0 || bounds.height <= 0) return false;
    for (let node = element, depth = 0; node && depth < 64; node = node.parentElement, depth++) {
      if (node.matches("[hidden], [inert], [aria-hidden='true']")) return false;
      const style = node.ownerDocument.defaultView.getComputedStyle(node);
      if (style.display === "none" || style.visibility !== "visible" || Number(style.opacity) === 0) return false;
      if (!node.parentElement) return true;
    }
    return false;
  }

  function text(element) {
    let value = "";
    let node = element.firstChild;
    for (let visited = 0; node && visited < 48 && value.length < 160; visited++) {
      if (node.nodeType === Node.TEXT_NODE) {
        value += node.data.slice(0, 160 - value.length);
      } else if (node.nodeType === Node.ELEMENT_NODE && node.firstChild && !node.matches(skip) && visible(node)) {
        node = node.firstChild;
        continue;
      }
      while (node !== element && !node.nextSibling) node = node.parentNode;
      node = node === element ? null : node.nextSibling;
    }
    return value.replace(/\s+/g, " ").trim();
  }

  function first(scope, selector, accept = () => true) {
    const nodes = scope.querySelectorAll(selector);
    for (let i = 0; i < Math.min(80, nodes.length) && performance.now() < deadline; i++) {
      const node = nodes[i];
      if (visible(node) && accept(node)) return node;
    }
    return null;
  }

  function control(scope, selector, label) {
    return first(scope, selector, node => label.test((node.getAttribute("aria-label") || text(node)).trim()));
  }

  function href(anchor) {
    const raw = anchor?.getAttribute("href");
    if (!raw || raw.length > 2048 || /[\\\s]/.test(raw)) return null;
    try {
      const url = new URL(raw, anchor.ownerDocument.URL);
      if (url.protocol === "https:" && url.origin === location.origin && !url.username && !url.password) return url;
    } catch {}
    return null;
  }

  function neteaseRoute(url) {
    return url.pathname === "/" && url.hash.startsWith("#/") && !url.hash.startsWith("#//")
      ? new URL(url.hash.slice(1), url.origin) : url;
  }

  function identifier(url, key) {
    const matches = [...url.searchParams].filter(([name]) => name.toLowerCase() === key);
    if (matches.length === 1 && matches[0][0] === key && number.test(matches[0][1])) return matches[0][1];
    return "";
  }

  // Limit what crosses into Swift to item routes and their public IDs. Swift validates and normalizes them again.
  function itemRoute(url, kind) {
    if (!url || url.pathname.length > 1024) return "";
    const path = url.pathname;
    switch (site) {
    case "netease": {
      const route = neteaseRoute(url);
      const pattern = kind === "playlist" ? /^\/(?:(?:my\/)?m\/)?playlist$/ : /^\/(?:m\/)?song$/;
      const id = identifier(route, "id");
      return pattern.test(route.pathname) && id ? url.origin + route.pathname + "?id=" + id : "";
    }
    case "qq": {
      const pattern = kind === "playlist"
        ? /^\/n\/(?:ryqq(?:_v2)?\/playlist\/[1-9]\d{0,19}\/?|yqq\/playlist\/[1-9]\d{0,19}\.html)$/
        : /^\/n\/(?:ryqq(?:_v2)?\/songDetail\/[A-Za-z0-9]{1,32}\/?|yqq\/song\/[A-Za-z0-9]{1,32}\.html)$/;
      return pattern.test(path) ? url.origin + path : "";
    }
    case "kugou": {
      const pattern = kind === "playlist" ? /^\/songlist\/gcid_[a-z0-9]{1,48}\/?$/ : /^\/mixsong\/[a-z0-9]{1,32}\.html$/;
      return pattern.test(path) ? url.origin + path : "";
    }
    case "apple": {
      if (kind === "playlist") {
        return /^(?:\/library\/playlist\/p\.[A-Za-z0-9_-]{1,96}|\/[a-z]{2}\/playlist\/(?:[^/]+\/)?pl\.[A-Za-z0-9_-]{1,90})\/?$/.test(path)
          ? url.origin + path : "";
      }
      if (/^\/[a-z]{2}\/song\/(?:[^/]+\/)?[1-9]\d{0,19}\/?$/.test(path)) return url.origin + path;
      const id = identifier(url, "i");
      return id && /^\/[a-z]{2}\/album\/(?:[^/]+\/)?[1-9]\d{0,19}\/?$/.test(path)
        ? url.origin + path + "?i=" + id : "";
    }
    }
    return "";
  }

  function rows(doc, selector, kind, rowSelector, subtitleSelector) {
    const result = [];
    const seen = new Set();
    const links = doc.querySelectorAll(selector);
    for (let i = 0; i < Math.min(400, links.length) && result.length < 100 && performance.now() < deadline; i++) {
      const link = links[i];
      const item = itemRoute(href(link), kind);
      if (!item || seen.has(item) || !visible(link) || link.closest(excluded)) continue;
      const name = text(link);
      if (!name) continue;
      const row = rowSelector ? link.closest(rowSelector) : null;
      const subtitle = row ? first(row, subtitleSelector) : null;
      seen.add(item);
      result.push({ href: item, name, subtitle: subtitle ? text(subtitle) : "" });
    }
    return result;
  }

  const excluded = "aside, [role='complementary'], .recommend, .recommendation, .mod_recommend, [data-testid*='recommend']";
  const doc = document;
  const page = new URL(location.href);
  let scope = doc;
  let route = page;
  if (site === "netease") {
    const frame = first(doc, "iframe#g_iframe");
    try {
      const childURL = frame && new URL(frame.contentWindow.location.href);
      if (childURL?.origin === page.origin && frame.contentDocument) {
        scope = frame.contentDocument;
        route = childURL;
      }
    } catch {} // A cross-origin frame is intentionally outside the read.
  }

  const evidence = { signedIn: false, signedOut: false, name: "", library: false };
  let profileName = null;
  let playlistSelector = "";
  let libraryPlaylistScope = scope;
  let trackSelector = "";
  let libraryTrackScope = scope;
  let rowSelector = "";
  let subtitleSelector = "";
  switch (site) {
  case "netease": {
    const shell = neteaseRoute(page);
    route = neteaseRoute(route);
    const profile = first(doc, "#g-topbar .m-tophead .head a.mask[href]", node => {
      const link = href(node);
      return link?.pathname === "/user/home" && identifier(link, "id");
    });
    evidence.signedIn = !!(profile || control(doc, "#g-topbar .m-tophead [data-action='logout']", signOutText));
    evidence.signedOut = !!(control(doc, "#g-topbar .m-tophead [data-action='login'], .n-pglg .u-btn2", signInText)
      || (scope !== doc && control(scope, ".n-pglg .u-btn2", signInText)));
    profileName = first(doc, "#g-topbar .m-tophead a.name");
    const mine = /^\/my(?:\/m\/(?:music|playlist))?\/?$/;
    evidence.library = mine.test(route.pathname) && mine.test(shell.pathname) && !!first(scope, ".n-minelst");
    playlistSelector = ".n-minelst a[href]";
    trackSelector = evidence.library ? "#g-mymusic .m-table a[href], #m-playlist .m-table a[href]"
      : "#m-playlist .m-table a[href]";
    rowSelector = "tr";
    subtitleSelector = "td:nth-child(4) .text, td:nth-child(4) .tt";
    break;
  }
  case "qq": {
    const profileEntry = /^\/n\/ryqq(?:_v2)?\/profile\/?$/;
    const profilePage = /^\/n\/ryqq(?:_v2)?\/profile(?:\/(?:create|like\/(?:song|playlist)))?\/?$/;
    const ownRoute = profilePage.test(page.pathname) && !page.search && !page.hash;
    if (ownRoute && first(doc, ".mod_loading")) return { loading: true };
    const atEntry = ownRoute && profileEntry.test(page.pathname);
    const ownedTab = atEntry
      && control(doc, ".mod_tab [role='tab'], .mod_tab .mod_tab__item, .mod_profile h2",
      /^(?:我喜欢|我创建的歌单|我收藏的歌单|创建的歌单|收藏的歌单|我的歌单)$/);
    const profile = ownRoute && first(doc, ".mod_profile .profile__name, .mod_profile .profile__tit", node => text(node).length > 0);
    const profileHeader = profile && profile.closest(".mod_profile");
    // QQ renders this privacy control only for the owner of the displayed profile.
    const owner = profileHeader && first(profileHeader, "a.sprite.btn_lock, a.sprite.btn_unlock",
      node => !node.closest(excluded));
    const accountLink = first(doc, ".mod_top_login a.top_login__link[href]", node => {
      const link = href(node);
      return link && profileEntry.test(link.pathname) && !link.search && !link.hash && !signInText.test(text(node));
    });
    evidence.signedIn = !!(control(doc, ".mod_top_login a, .mod_popup_user a, .mod_popup_user button", signOutText)
      || accountLink || owner || (ownedTab && profile));
    evidence.signedOut = !!control(doc, ".mod_top_login .top_login__link, .mod_profile_unlogin button, .mod_profile_unlogin a", signInText);
    profileName = first(doc, ".mod_popup_user .popup_user__name") || profile;
    evidence.library = !!(profile && (atEntry ? ownedTab : owner));
    playlistSelector = ":is(.main, main) :is(.mod_playlist, .mod_playlist_text) .playlist__title a[href]";
    trackSelector = ".main .mod_songlist .songlist__songname_txt a[href], main .mod_songlist .songlist__songname_txt a[href]";
    rowSelector = ".songlist__item";
    subtitleSelector = ".songlist__artist";

    if (personalQQ && evidence.library && !evidence.signedOut) {
      const portrait = first(profileHeader, "img.profile__cover, .profile__cover img");
      evidence.qqAvatar = qqAvatarKey(portrait?.getAttribute("src"), page.href);
      if (evidence.qqAvatar) evidence.qqProfileName = text(first(profileHeader, ".profile__name") || profile);
    }

    function selectedTab(tabbar, expectedTab) {
      const selector = ":scope > a.mod_tab__item.mod_tab__current";
      const tab = tabbar && first(tabbar, selector);
      return tab?.getAttribute("data-tab") === expectedTab && href(tab)?.href === page.href
        && !first(tabbar, selector, node => node !== tab);
    }

    if (owner && (page.pathname.endsWith("/like/song") || (personalQQ && page.pathname.endsWith("/like/song/")))) {
      // Both profile navigation levels and the rendered content must match the current route.
      const main = first(doc, ".main--profile", node => !node.closest(excluded));
      const likes = main && first(main, ":scope > #like_box");
      const selected = likes && selectedTab(first(main, ":scope > .profile_nav.mod_tab"), "like")
        && selectedTab(first(likes, ":scope > .mod_tab"), "like_song");
      const content = selected && first(likes, ":scope > .profile_cont > :is(#like_song_box, #cgi_none_box)",
        node => !node.closest(excluded));
      libraryTrackScope = content?.id === "like_song_box" ? content : null;
      evidence.showsFavorites = !!content;
      evidence.emptyFavorites = content?.id === "cgi_none_box";
      trackSelector = ".mod_songlist .songlist__songname_txt a[href]";
    }
    if (personalQQ && owner && /\/create\/?$/.test(page.pathname)) {
      const main = first(doc, ".main--profile", node => !node.closest(excluded));
      const tabs = main && first(main, ":scope > .profile_nav.mod_tab");
      const created = main && first(main, ":scope > #create_box");
      if (tabs || created) {
        libraryPlaylistScope = (!tabs || selectedTab(tabs, "create")) ? created : null;
        playlistSelector = ":is(.mod_playlist, .mod_playlist_text) .playlist__title a[href]";
        evidence.qqPlaylistSource = !!(tabs && libraryPlaylistScope);
        evidence.emptyPlaylists = !!(libraryPlaylistScope && first(libraryPlaylistScope, "#cgi_none_box"));
      }
    }
    break;
  }
  case "kugou": {
    profileName = first(doc, "._userinfoBox .cmhead1_sp1", node => {
      const name = text(node);
      return !!name && !/登录|登入|登錄|游客|訪客|guest/i.test(name);
    });
    evidence.signedIn = !!(profileName || control(doc, ".cmhead1 ._userinfoBox a._logout", signOutText));
    evidence.signedOut = !!control(doc, ".cmhead1 ._login", signInText);
    const owned = "main [aria-label='我的歌单'], main [aria-label='我的收藏']";
    evidence.library = /^\/newuc\/user\/uc\/type=edit\/?$/.test(page.pathname) && page.search === "" && !!first(doc, owned);
    playlistSelector = "main [aria-label='我的歌单'] a[href], main [aria-label='我的收藏'] a[href]";
    trackSelector = evidence.library ? "main [aria-label='我的收藏'] a[href], main [aria-label='我喜欢'] a[href]"
      : "main .songlist a[href], .songlist_main .songlist a[href], .pc_temp_songlist a[href]";
    rowSelector = "li, tr";
    subtitleSelector = ".songlist__artist, .pc_temp_singer";
    break;
  }
  case "apple": {
    const nav = "[data-testid='navigation-content']";
    const auth = "[data-testid='auth-content']";
    const privatePlaylist = first(doc, nav + " a[href]", node => /^\/library\/playlist\/p\.[A-Za-z0-9_-]+\/?$/.test(href(node)?.pathname || ""));
    const libraryLinks = first(doc, nav + " a[href]", node => /^\/library\/(?:recently-added|songs|albums|artists)\/?$/.test(href(node)?.pathname || ""));
    const createPlaylist = control(doc, nav + " button, " + nav + " [role='button']",
      /^(?:新建歌单|创建歌单|新增播放列表|新增播放清單|new playlist|create playlist)$/i);
    evidence.signedIn = !!(privatePlaylist || (libraryLinks && createPlaylist)
      || control(doc, auth + " button, [data-testid='account-menu'] [role='menuitem']", signOutText));
    evidence.signedOut = !!control(doc, auth + " button, " + auth + " a, " + auth + " [role='button']", signInText);
    evidence.library = !!(privatePlaylist || libraryLinks) && /^\/library\/(?:recently-added|songs|playlist\/p\.[A-Za-z0-9_-]+)\/?$/.test(page.pathname);
    playlistSelector = nav + " a[href*='/library/playlist/p.'], "
      + nav + " [data-testid='navigation-items-playlists'] a[href]";
    trackSelector = "main [data-testid='tracklist-row'] a[href], main .songs-list-row a[href]";
    rowSelector = "[data-testid='tracklist-row'], .songs-list-row";
    subtitleSelector = "[data-testid='tracklist-artist'], .songs-list-row__by-line";
    break;
  }
  }

  if (doc.readyState === "loading" || scope.readyState === "loading") return { loading: true };
  if (!evidence.signedIn || evidence.signedOut) return evidence;

  const displayName = profileName ? text(profileName) : "";
  if (/[\p{L}]/u.test(displayName) && !/[@＠]|\d{6}|[*＊]{2}/.test(displayName)) evidence.name = displayName;
  if (evidence.library) {
    evidence.playlists = libraryPlaylistScope ? rows(libraryPlaylistScope, playlistSelector, "playlist") : [];
    evidence.libraryTracks = libraryTrackScope
      ? rows(libraryTrackScope, trackSelector, "track", rowSelector, subtitleSelector) : [];
  } else if (selectedPlaylist) {
    const target = itemRoute(route, "playlist");
    // NetEase may display the selected URL through its same-origin frame.
    const sameSelection = site !== "netease" ||
      identifier(route, "id") === identifier(neteaseRoute(new URL(selectedPlaylist)), "id");
    if (target && sameSelection) {
      evidence.playlistPage = target;
      evidence.playlistTracks = rows(scope, trackSelector, "track", rowSelector, subtitleSelector);
    }
  }
  return evidence;
  """#
}
