import Foundation
import WebKit

@main
@MainActor
enum AccountSiteReaderTests {
  private struct CheckFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
  }

  // The reader's requested navigations are recorded. Fixture documents use WebKit's simulated response API.
  private final class OfflineWebView: WKWebView {
    var requested: URL?
    var fixtures: [URL: String] = [:]
    var requests = [URL]()
    var stops = 0
    var backgroundLoading = false

    override var isLoading: Bool { backgroundLoading || super.isLoading }

    override func load(_ request: URLRequest) -> WKNavigation? {
      requested = request.url
      guard let url = request.url else { return nil }
      requests.append(url)
      guard let content = fixtures[url] else { return nil }
      return simulate(request, content)
    }

    override func stopLoading() {
      stops += 1
      super.stopLoading()
    }

    private func simulate(_ request: URLRequest, _ content: String) -> WKNavigation {
      let html = """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy"
          content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; frame-src about:">
        </head><body>\(content)</body></html>
        """
      return loadSimulatedRequest(request, responseHTML: html)
    }

    func show(_ page: String, _ content: String) async throws {
      let request = URLRequest(url: URL(string: page)!)
      _ = simulate(request, content)
      for _ in 0..<100 {
        if url == request.url && !isLoading { return }
        try await Task.sleep(nanoseconds: 30_000_000)
      }
      throw CheckFailure("Fixture did not finish loading: \(request.url?.path ?? "")")
    }
  }

  private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw CheckFailure(message) }
  }

  static func main() async throws {
    try routes()
    try await sodaClient()
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    let view = OfflineWebView(frame: CGRect(x: 0, y: 0, width: 1024, height: 768), configuration: configuration)
    try await netease(view)
    try await qq(view)
    try await qqFavorites(view)
    try await qqSignIn(view)
    try await qqSignInSupplement(view)
    try await qqCurrentWebsiteIdentity(view)
    try await qqLibraryPaging(view)
    try await kugou(view)
    try await apple(view)
    try await foreignPage(view)
    print("PASS: provider DOM fixtures, offline QQ sign-in, native library pagination and playback gates, read isolation, and Soda client policy")
  }

  private static func sodaClient() async throws {
    let appURL = URL(fileURLWithPath: "/fixture/Soda.app")
    var candidate: URL? = appURL
    var trusted = true
    var launchFails = false
    var steps = [String]()

    func open(arguments: Any? = nil) async throws {
      try await SodaClient.open(
        arguments: arguments,
        locate: { bundleID in
          steps.append("locate \(bundleID)")
          return candidate
        },
        isTrusted: { url in
          steps.append("verify \(url.path)")
          return trusted
        },
        launch: { url in
          steps.append("launch \(url.path)")
          if launchFails { throw CheckFailure("Fixture launch failed") }
        })
    }

    func expectFailure(_ expected: AccountFailure, arguments: Any? = nil) async throws {
      do {
        try await open(arguments: arguments)
        throw CheckFailure("Expected \(expected.code)")
      } catch let actual as AccountFailure {
        try expect(actual.code == expected.code && actual.message == expected.message,
                   "Unexpected launch failure: \(actual.code), \(actual.message)")
      }
    }

    try await expectFailure(AccountFailure.invalidArguments, arguments: ["path": appURL.path])
    try await expectFailure(AccountFailure.invalidArguments, arguments: ["url": "https://example.invalid"])
    try await expectFailure(AccountFailure.invalidArguments, arguments: [String: Any]())
    try expect(steps.isEmpty, "Arguments must be rejected before any lookup")

    let locateSteps = ["locate com.soda.music"]
    let verifySteps = locateSteps + ["verify /fixture/Soda.app"]
    let launchSteps = verifySteps + ["launch /fixture/Soda.app"]
    candidate = nil
    try await expectFailure(AccountFailure.sodaClientMissing)
    try expect(steps == locateSteps, "Only lookup is allowed without a candidate")

    steps.removeAll()
    candidate = appURL
    trusted = false
    try await expectFailure(AccountFailure.sodaClientUntrusted)
    try expect(steps == verifySteps, "An untrusted candidate must never launch")

    steps.removeAll()
    trusted = true
    try await open()
    try expect(steps == launchSteps, "The verified URL must be opened once")

    steps.removeAll()
    launchFails = true
    try await expectFailure(AccountFailure.sodaClientOpenFailed)
    try expect(steps == launchSteps, "A failed launch must not be retried automatically")
  }

  private static let qqLibrary = "https://y.qq.com/n/ryqq_v2/profile"

  private static func routes() throws {
    let accepted: [(AccountSiteReader.Site, String, String)] = [
      (.netease, "https://music.163.com/playlist?utm_source=a&id=123", "https://music.163.com/#/playlist?id=123"),
      (.netease, "https://y.music.163.com/m/song?id=456&userid=3", "https://music.163.com/#/song?id=456"),
      (.qq, "https://y.qq.com/n/ryqq/playlist/123?from=home", "https://y.qq.com/n/ryqq_v2/playlist/123"),
      (.qq, "https://y.qq.com/n/yqq/song/0039MnYb0qxYhV.html#source", "https://y.qq.com/n/ryqq_v2/songDetail/0039MnYb0qxYhV"),
      (.kugou, "https://www.kugou.com/songlist/gcid_abc9?f=1", "https://www.kugou.com/songlist/gcid_abc9/"),
      (.kugou, "https://kugou.com/mixsong/glj119e9.html?share=1", "https://www.kugou.com/mixsong/glj119e9.html"),
      (.apple, "https://music.apple.com/library/playlist/p.abc-123?l=en", "https://music.apple.com/library/playlist/p.abc-123"),
      (.apple, "https://music.apple.com/cn/playlist/%E9%9F%B3%E4%B9%90/pl.abc?at=test", "https://music.apple.com/cn/playlist/pl.abc"),
      (.apple, "https://music.apple.com/us/album/test/123?i=456&ls=1", "https://music.apple.com/us/song/456"),
    ]
    for (site, raw, expected) in accepted {
      let actual = try site.destination(raw).absoluteString
      try expect(actual == expected, "Unexpected canonical route: \(raw) → \(actual)")
      let repeated = try site.destination(actual).absoluteString
      try expect(repeated == actual, "Canonicalization was not idempotent: \(actual)")
    }

    let rejected: [(AccountSiteReader.Site, String)] = [
      (.netease, "/playlist?id=123"),
      (.netease, "http://music.163.com/playlist?id=123"),
      (.netease, "https://music.163.com:444/playlist?id=123"),
      (.netease, "https://music.163.com@evil.example/playlist?id=123"),
      (.netease, "https://evil.example@music.163.com/playlist?id=123"),
      (.netease, "https://music.163.com.evil.example/playlist?id=123"),
      (.netease, "https://%6dusic.163.com/playlist?id=123"),
      (.netease, "https://music.163.com\\@evil.example/playlist?id=123"),
      (.netease, "https://music.163.com/#//evil.example/playlist?id=123"),
      (.netease, "https://music.163.com/#/playlist?id=123&id=456"),
      (.netease, "https://music.163.com/#/playlist?id=123&ID=456"),
      (.netease, "https://music.163.com/song?id=0"),
      (.netease, "https://music.163.com/playlist?id=https%3A%2F%2Fevil.example"),
      (.qq, "https://graph.qq.com/n/ryqq/playlist/123"),
      (.qq, "https://y.qq.com/n/ryqq/profile?uin=123"),
      (.qq, "https://y.qq.com/n/ryqq_v2/playlist/abc"),
      (.qq, "https://y.qq.com/n/ryqq_v2/songDetail/abc%2Fdef"),
      (.kugou, "https://www.kugou.com/newuc/login/outlogin"),
      (.kugou, "https://www.kugou.com/yy/album/single/123.html"),
      (.apple, "https://idmsa.apple.com/us/song/123"),
      (.apple, "https://music.apple.com/us/album/song/123"),
      (.apple, "https://music.apple.com/us/album/song/123?i=456&i=789"),
      (.apple, "https://music.apple.com/us/album/%2F%2Fevil.example/123?i=456"),
      (.apple, "https://music.apple.com/us/playlist/%2E%2E/pl.abc"),
      (.apple, "https://music.apple.com/library/playlist/p.foo.bar"),
      (.apple, "javascript:alert(1)"),
    ]
    for (site, raw) in rejected {
      try expect((try? site.destination(raw)) == nil, "Accepted unsafe route: \(raw)")
    }
    for site in [AccountSiteReader.Site.netease, .kugou, .apple] {
      for shortcut in ["login", "library"] {
        let url = try site.destination(shortcut)
        try expect(url.scheme == "https" && url.host == site.website.host, "Wrong entry for \(site) \(shortcut)")
      }
    }
    let qq = AccountSiteReader.Site.qq
    let library = try qq.destination("library")
    try expect(library.absoluteString == qqLibrary && qq.canRead(library), "Wrong QQ library entry")
    try expect(qq.website.entryURL.absoluteString == "https://y.qq.com/", "Wrong QQ website entry")
    for path in ["/portal//wx_redirect.html/", "/portal%2Fwx_redirect.html"] {
      let callback = URL(string: "https://y.qq.com\(path)")!
      try expect(!qq.canRead(callback), "QQ callback path variant escaped read isolation")
    }
  }

  private static let neteaseAccount = """
    <header id="g-topbar"><div class="m-tophead">
      <div class="head"><a class="mask" href="/user/home?id=808">账户菜单</a></div>
      <a class="name" href="/user/home?id=808">测试听众</a>
    </div></header>
    """

  private static func netease(_ view: OfflineWebView) async throws {
    let library = "https://music.163.com/#/my"
    try await view.show(library, neteaseAccount + """
      <div id="g-mymusic">
        <ul class="n-minelst">
          <li><a href="/#/playlist?id=123&userid=808">自建歌单</a></li>
          <li><a href="/playlist?id=123">重复歌单</a></li>
          <li><a href="/playlist?id=555" style="display:none">隐藏歌单</a></li>
          <li><a href="/playlist?id=556" aria-hidden="true">隐藏歌单</a></li>
          <li><a href="https://music.163.com.test.invalid/playlist?id=557">外链</a></li>
          <li><a href="/playlist?id=558"><span hidden>隐藏内容</span></a></li>
          <li><a href="/playlist?id=559"><textarea>密码字段</textarea></a></li>
        </ul>
        <table class="m-table"><tr><td>1</td><td><a href="/song?id=456">曲目</a></td>
          <td>3:10</td><td><span class="text">艺人</span></td></tr></table>
      </div>
      <section class="recommend"><a href="/playlist?id=888">推荐歌单</a></section>
      """)
    let value = try await read(view, "netease", "signedIn", playlists: ["https://music.163.com/#/playlist?id=123"],
      tracks: ["https://music.163.com/#/song?id=456"])
    try expect(value["name"] as? String == "测试听众", "Missing NetEase nickname")
    let track = (value["tracks"] as? [[String: String]])?.first
    try expect(track?["subtitle"] == "艺人", "Missing NetEase track artist")

    try await view.show("https://music.163.com/my/", neteaseAccount + """
      <iframe id="g_iframe"></iframe>
      <script>
        const child = document.querySelector("#g_iframe").contentDocument;
        child.open();
        child.write('<ul class="n-minelst"><li><a href="/playlist?id=773">框架歌单</a></li></ul>');
        child.close();
      </script>
      """)
    _ = try await read(view, "netease", "signedIn", playlists: ["https://music.163.com/#/playlist?id=773"])

    let playlist = "https://music.163.com/#/playlist?id=123"
    let detail = neteaseAccount + """
      <div id="m-playlist"><table class="m-table"><tr><td><a href="/song?id=987">歌单曲目</a></td></tr></table></div>
      <aside><a href="/song?id=654">推荐曲目</a></aside>
      """
    try await view.show(playlist, detail)
    _ = try await read(view, "netease", "signedIn")
    try AccountSiteReader.open(view, provider: "netease", destination: "https://music.163.com/playlist?id=123&userid=808")
    try expect(view.requested?.absoluteString == playlist, "Reader did not navigate to the canonical playlist")
    _ = try await read(view, "netease", "signedIn", tracks: ["https://music.163.com/#/song?id=987"])
    try AccountSiteReader.open(view, provider: "netease", destination: "https://music.163.com/playlist?id=777")
    _ = try await read(view, "netease", "signedIn")

    try await view.show("https://music.163.com/#/login", """
      <div id="g-topbar"><div class="m-tophead"><a data-action="login" href="#">登录</a></div></div>
      <iframe id="g_iframe" sandbox srcdoc='<div class="n-minelst"><a href="/playlist?id=123">跨域</a></div>'></iframe>
      <textarea><div id="g-topbar">伪账号</div></textarea>
      """)
    _ = try await read(view, "netease", "signedOut")
  }

  private static func qq(_ view: OfflineWebView) async throws {
    let personal = """
      <div class="mod_profile"><h2 class="profile__tit">样本用户</h2></div>
      <div class="mod_tab"><a class="mod_tab__item">我创建的歌单</a></div>
      <main>
        <div class="mod_playlist"><h3 class="playlist__title"><a href="/n/ryqq_v2/playlist/123">我的歌单</a></h3></div>
        <div class="mod_songlist"><div class="songlist__item">
          <span class="songlist__songname_txt"><a href="/n/ryqq_v2/songDetail/abcXYZ">曲目</a></span>
          <span class="songlist__artist">艺人</span>
        </div></div>
        <aside class="mod_playlist"><h3 class="playlist__title"><a href="/n/ryqq_v2/playlist/789">推荐</a></h3></aside>
      </main>
      """
    try await qqWebsiteLogin(view)
    try await view.show(qqLibrary, personal)
    _ = try await read(view, "qq", "signedIn",
      playlists: ["https://y.qq.com/n/ryqq_v2/playlist/123"], tracks: ["https://y.qq.com/n/ryqq_v2/songDetail/abcXYZ"])
    try await view.show("https://y.qq.com/n/ryqq_v2/profile?uin=other", personal)
    _ = try await read(view, "qq", "unknown")
    try await view.show("https://y.qq.com/", "<span class='mod_top_login'><a class='top_login__link'>登录</a></span>" + personal)
    _ = try await read(view, "qq", "signedOut")
    try await view.show("https://y.qq.com/n/ryqq_v2/profile", """
      <span class="mod_top_login"><a class="top_login__link">登录</a></span>
      """ + personal)
    _ = try await read(view, "qq", "unknown")
    try await view.show("https://y.qq.com/n/ryqq/profile", """
      <span class="mod_top_login"><a class="top_login__link">登录</a></span>
      <div class="mod_loading">加载中</div>
      """)
    _ = try await read(view, "qq", "loading")
    let selected = "https://y.qq.com/n/ryqq_v2/playlist/123"
    try AccountSiteReader.open(view, provider: "qq", destination: selected)
    try await view.show(selected, """
      <span class="mod_top_login"><a class="top_login__link" href="/n/ryqq_v2/profile">个人头像</a></span>
      <main><div class="mod_songlist"><div class="songlist__item">
        <span class="songlist__songname_txt"><a href="/n/ryqq_v2/songDetail/abcdef">曲目</a></span>
      </div></div></main>
      """)
    _ = try await read(view, "qq", "signedIn", tracks: ["https://y.qq.com/n/ryqq_v2/songDetail/abcdef"])
  }

  private static func qqWebsiteLogin(_ view: OfflineWebView) async throws {
    try await view.show("https://y.qq.com/", "")
    try AccountSiteReader.open(view, provider: "qq", destination: "login")
    guard let first = view.requested else { throw CheckFailure("QQ login did not request navigation") }
    let firstState = try qqLoginState(in: first)
    try AccountSiteReader.open(view, provider: "qq", destination: "login")
    guard let second = view.requested else { throw CheckFailure("QQ login did not request navigation again") }
    let secondState = try qqLoginState(in: second)
    try expect(firstState != secondState, "QQ website login reused its state")
    try expect((try? AccountSiteReader.open(view, provider: "qq", destination: first.absoluteString)) == nil,
      "QQ login accepted an externally supplied authorization URL")
    try expect(view.requested == second, "Rejected QQ login URL attempted a navigation")

    let site = AccountSiteReader.Site.qq
    let callback = "https://y.qq.com/portal/wx_redirect.html?login_type=1#fixture"
    for page in [second, URL(string: callback)!, URL(string: "https://y.qq.com/portal/%77x_redirect.html")!] {
      try expect(site.website.allows(page) && !site.canRead(page), "QQ login page escaped read isolation")
      try await view.show(page.absoluteString, """
        <div class="mod_top_login"><a class="top_login__link">登录</a></div>
        <div class="mod_popup_user"><span class="popup_user__name">合成样本</span></div>
        """)
      let value = try await read(view, "qq", "unknown")
      try expect(value["message"] as? String == "请先在官网完成登录，返回音乐页面后同步"
        && value["name"] as? String == "", "QQ login page did not return the native read restriction")
    }

    try AccountSiteReader.open(view, provider: "qq", destination: "library")
    try expect(view.requested?.absoluteString == qqLibrary, "QQ login session could not open the library")
  }

  private static func qqFavorites(_ view: OfflineWebView) async throws {
    let base = "/n/ryqq_v2/profile"
    let account = """
      <span class="mod_top_login"><a class="top_login__link" href="\(base)">个人头像</a></span>
      """
    let owner = """
      <div class="mod_profile"><h1 class="profile__tit"><span class="profile__name">样本用户</span></h1>
        <a class="sprite btn_unlock">锁定</a>
      </div>
      """
    func songList(_ id: String) -> String {
      """
      <div class="mod_songlist"><div class="songlist__item">
        <span class="songlist__songname_txt"><a href="/n/ryqq_v2/songDetail/\(id)">曲目</a></span>
        <span class="songlist__artist">艺人</span>
      </div></div>
      """
    }
    let songPanel = """
      <div id="like_song_box" class="js_sub">\(songList("favorite"))
        <aside>\(songList("recommended"))</aside>
      </div>
      """
    func library(
      _ panel: String, songClass: String = "mod_tab__current", playlistClass: String = "",
      songURL: String? = nil, outside: String = ""
    ) -> String {
      """
      <div class="main main--profile profile_exclusive">
        <div class="mod_tab profile_nav" id="nav">
          <a class="mod_tab__item mod_tab__current" data-tab="like" href="\(base)/like/song">我喜欢</a>
          <a class="mod_tab__item" data-tab="create" href="\(base)/create">我创建的歌单</a>
        </div>
        <div class="js_box" id="like_box">
          <div class="mod_tab">
            <a class="mod_tab__item \(songClass)" data-tab="like_song" href="\(songURL ?? base + "/like/song")">歌曲 1</a>
            <a class="mod_tab__item \(playlistClass)" data-tab="like_playlist" href="\(base)/like/playlist">歌单 1</a>
          </div>
          <div class="profile_cont">\(panel)</div>
        </div>
        \(outside)
      </div>
      """
    }
    let favoritesURL = qqLibrary + "/like/song"
    let track = "https://y.qq.com/n/ryqq_v2/songDetail/favorite"
    try await view.show(favoritesURL, account + owner + library(songPanel, outside: songList("stale")))
    _ = try await read(view, "qq", "signedIn", tracks: [track], showsFavorites: true)

    // Older QQ routes use the same public DOM markers.
    let legacy = "/n/ryqq/profile"
    try await view.show("https://y.qq.com\(legacy)/like/song",
      (account + owner + library(songPanel)).replacingOccurrences(of: base, with: legacy))
    _ = try await read(view, "qq", "signedIn", tracks: [track], showsFavorites: true)

    try await view.show(favoritesURL, account + owner
      + library("<div id='cgi_none_box'>暂无歌曲</div>", outside: songList("stale")))
    _ = try await read(view, "qq", "signedIn", showsFavorites: true)

    let playlist = "https://y.qq.com/n/ryqq_v2/playlist/123"
    let playlistPanel = """
      <div id="like_playlist_box" class="mod_playlist_text">
        <h4 class="playlist__title"><a href="\(playlist)">我喜欢</a></h4>
      </div>
      """
    try await view.show(qqLibrary + "/like/playlist", account + owner
      + library(playlistPanel, songClass: "", playlistClass: "mod_tab__current"))
    _ = try await read(view, "qq", "signedIn", playlists: [playlist])

    try await view.show(qqLibrary + "/create", account + owner + library(playlistPanel))
    _ = try await read(view, "qq", "signedIn", playlists: [playlist])

    try await view.show(favoritesURL + "?uin=fixture", account + owner + library(songPanel))
    _ = try await read(view, "qq", "signedIn")
    try await view.show(favoritesURL, account + library(songPanel))
    _ = try await read(view, "qq", "signedIn")
    try await view.show("https://y.qq.com/", account + owner + library(songPanel))
    _ = try await read(view, "qq", "signedIn")

    for content in [library(songPanel, songClass: ""), library(songPanel, playlistClass: "mod_tab__current"),
                    library(songPanel, songURL: base + "/like/song?uin=fixture"),
                    library("<div hidden>\(songPanel)</div>"),
                    library(songPanel).replacingOccurrences(of: "mod_tab profile_nav", with: "mod_tab")] {
      try await view.show(favoritesURL, account + owner + content)
      _ = try await read(view, "qq", "signedIn")
    }
    try await view.show(favoritesURL, account + owner + library(playlistPanel))
    _ = try await read(view, "qq", "signedIn", playlists: [playlist])

    try await view.show(favoritesURL, "<div class='mod_loading'>加载中</div>" + owner + library(songPanel))
    _ = try await read(view, "qq", "loading")
    let login = "<div class='mod_top_login'><a class='top_login__link'>登录</a></div>"
    try await view.show(favoritesURL, login + library(songPanel))
    _ = try await read(view, "qq", "signedOut")
    try await view.show(favoritesURL, login + owner + library(songPanel))
    _ = try await read(view, "qq", "unknown")
  }

  private static func qqLoginState(in url: URL) throws -> UUID {
    guard let authorization = URLComponents(url: url, resolvingAgainstBaseURL: false),
          authorization.scheme == "https", authorization.host == "graph.qq.com",
          authorization.path == "/oauth2.0/authorize", authorization.fragment == nil,
          let query = authorization.queryItems, query.count == 6,
          let state = query.first(where: { $0.name == "state" })?.value, let stateID = UUID(uuidString: state),
          let redirect = query.first(where: { $0.name == "redirect_uri" })?.value,
          let callback = URLComponents(string: redirect), callback.scheme == "https", callback.host == "y.qq.com",
          callback.path == "/portal/wx_redirect.html", callback.fragment == nil else {
      throw CheckFailure("Invalid QQ authorization route or callback")
    }
    for (key, expected) in ["client_id": "100497308", "response_type": "code", "scope": "get_user_info", "display": "pc"] {
      try expect(query.contains(URLQueryItem(name: key, value: expected)), "Wrong QQ authorization parameter \(key)")
    }
    try expect(callback.queryItems == [URLQueryItem(name: "login_type", value: "1"), URLQueryItem(name: "surl", value: qqLibrary)],
      "QQ callback did not decode to its fixed library target")
    guard let encodedRedirect = authorization.percentEncodedQueryItems?.first(where: { $0.name == "redirect_uri" })?.value else {
      throw CheckFailure("Missing encoded QQ callback")
    }
    try expect(!encodedRedirect.contains(where: { ":/?=&+".contains($0) })
      && encodedRedirect.contains("%3Flogin_type%3D1%26surl%3Dhttps%253A%252F%252F"),
      "QQ callback and library were not encoded at separate query levels")
    return stateID
  }

  private static let qqFixtureRuntime = #"""
    const require = () => {};
    require.p = "/ryqq/";
    require.m = { 37: function() { return ["//u.y.qq.com/cgi-bin/musicu.fcg", "withCredentials"]; } };
    require.c = { 37: { exports: {
      c: request => fixture.legacy(request),
      j: () => ({ request: ([request]) => fixture.rpc(request) }),
      k: { getUin: () => fixture.uin },
    } } };
    const queue = [];
    queue.push = entry => {
      Object.assign(require.m, entry[1]);
      for (const [id] of entry[2]) entry[1][id](null, {}, require);
      return Array.prototype.push.call(queue, entry);
    };
    window.webpackJsonp = queue;
    """#

  private static func qqFixtureIdentity(name: String) -> String {
    """
    <script>
      window.fixture = {
        uin: 12345678,
        rpc: async () => [{code: 0, data: { info: { nick: '\(name)', headpic: '//thirdqq.qlogo.cn/g?b=oidb&k=current123' } }}],
        legacy: async () => { throw Error('Unexpected legacy request'); },
      };
      \(qqFixtureRuntime)
    </script>
    """
  }

  private static func qqSignIn(_ view: OfflineWebView) async throws {
    typealias SignIn = AccountSiteReader.QQSignIn
    let attempt = String(repeating: "a1", count: 16)
    try expect(SignIn.Attempt(["provider": "qq", "attempt": attempt]) != nil, "Invalid QQ attempt contract")
    try expect(SignIn.Attempt(["provider": "qq", "attempt": attempt])
      != SignIn.Attempt(["provider": "qq", "attempt": String(repeating: "b2", count: 16)]),
      "Different attempt IDs must not match for cancellation")
    for arguments: [String: Any] in [
      ["provider": "netease", "attempt": attempt], ["provider": "qq", "attempt": attempt.uppercased()],
      ["provider": "qq", "attempt": attempt + "0"], ["provider": "qq", "attempt": 123],
      ["provider": "qq", "attempt": attempt, "url": qqLibrary],
    ] {
      try expect(SignIn.Attempt(arguments) == nil, "Accepted invalid QQ attempt arguments")
    }

    let base = "/n/ryqq_v2/profile"
    let owner = """
      <div class="mod_profile"><h2 class="profile__name">当前样本用户</h2>
        <img class="profile__cover" src="//thirdqq.qlogo.cn/g?b=oidb&amp;k=current123" width="80" height="80">
        <a class="sprite btn_unlock">锁定</a>
      </div>
      """
    let playlist = """
      <div class="mod_playlist"><h3 class="playlist__title"><a href="/n/ryqq_v2/playlist/123">本人歌单</a></h3></div>
      """
    let signIn = SignIn(loginTimeout: 6_000_000_000, libraryTimeout: 3_000_000_000)
    var revision = UUID()
    func commit(_ url: String, _ content: String) async throws {
      try await view.show(url, content)
      revision = UUID()
      signIn.didCommit(view.url)
    }

    try await commit(qqLibrary, owner + "<div class='mod_tab'><a class='mod_tab__item'>我创建的歌单</a></div>"
      + "<main>\(playlist.replacingOccurrences(of: "/123", with: "/999"))</main>")
    var finished = false
    let operation = Task {
      defer { finished = true }
      return try await signIn.snapshot(view, revision: { revision })
    }
    defer { operation.cancel() }
    try await Task.sleep(nanoseconds: 250_000_000)
    try expect(!finished, "A previously loaded personal profile completed a new sign-in")

    try await commit("https://graph.qq.com/oauth2.0/authorize", owner + "<main>\(playlist)</main>")
    try await commit("https://y.qq.com/portal/wx_redirect.html?fixture=1", owner + "<main>\(playlist)</main>")
    try await Task.sleep(nanoseconds: 250_000_000)
    try expect(!finished, "An authorization or callback document completed the sign-in")

    let favorites = qqLibrary + "/like/song"
    try await commit("https://y.qq.com/", owner + qqFixtureIdentity(name: "当前样本用户") + """
      <main class="main--profile">
        <div class="profile_nav mod_tab"><a class="mod_tab__item mod_tab__current" data-tab="like" href="\(base)/like/song">我喜欢</a></div>
        <div id="like_box">
          <div class="mod_tab"><a class="mod_tab__item mod_tab__current" data-tab="like_song" href="\(base)/like/song">歌曲</a></div>
          <div class="profile_cont"><div id="like_song_box"></div></div>
        </div>
        <section id="playlists"></section>
      </main>
      <script>
        setTimeout(() => {
          document.querySelector('#playlists').innerHTML = `\(playlist)`;
        }, 450);
        setTimeout(() => {
          document.querySelector('#like_song_box').innerHTML = `
            <div class="mod_songlist"><div class="songlist__item">
              <span class="songlist__songname_txt"><a href="/n/ryqq_v2/songDetail/liked123">本人喜欢的歌曲</a></span>
              <span class="songlist__artist">艺人</span>
            </div></div>`;
        }, 1050);
      </script>
      """)
    revision = UUID()
    _ = try await view.evaluateJavaScript("history.replaceState(null, '', '\(base)/like/song'); void 0")
    try await Task.sleep(nanoseconds: 250_000_000)
    try expect(!finished, "Personal profile skeleton completed before the SPA displayed the library")
    let completed = try await operation.value
    try expect(completed.revision == revision && completed.value["state"] as? String == "signedIn"
      && completed.value["name"] as? String == "当前样本用户", "Missing fresh signed-in profile evidence")
    try expect((completed.value["playlists"] as? [[String: String]])?.map { $0["id"] }
      == ["https://y.qq.com/n/ryqq_v2/playlist/123"], "Missing current playlist or stale playlist accepted")
    try expect(completed.value["showsFavorites"] as? Bool == true
      && (completed.value["tracks"] as? [[String: String]])?.map { $0["id"] }
      == ["https://y.qq.com/n/ryqq_v2/songDetail/liked123"], "Missing current favorites evidence")

    let headerOnly = SignIn(loginTimeout: 1_200_000_000, libraryTimeout: 700_000_000)
    headerOnly.didCommit(URL(string: "https://y.qq.com/portal/wx_redirect.html"))
    try await view.show(favorites, """
      <span class="mod_top_login"><a class="top_login__link" href="\(base)">个人头像</a></span>
      """)
    headerOnly.didCommit(view.url)
    do {
      _ = try await headerOnly.snapshot(view, revision: { revision })
      throw CheckFailure("QQ sign-in accepted a header without a verified personal library")
    } catch let error as AccountFailure {
      try expect(error.code == "timeout", "Unverified personal library did not time out")
    }

    let cancelled = Task { try await SignIn().snapshot(view, revision: { revision }) }
    cancelled.cancel()
    do {
      _ = try await cancelled.value
      throw CheckFailure("Cancelled QQ sign-in returned a snapshot")
    } catch is CancellationError {}
  }

  private static func qqSignInSupplement(_ view: OfflineWebView) async throws {
    typealias SignIn = AccountSiteReader.QQSignIn
    let base = "/n/ryqq_v2/profile"
    let favorites = URL(string: qqLibrary + "/like/song")!
    let created = URL(string: qqLibrary + "/create")!
    let root = URL(string: qqLibrary)!
    let callback = URL(string: "https://y.qq.com/portal/wx_redirect.html")!
    let playlistID = "https://y.qq.com/n/ryqq_v2/playlist/123"
    let favoriteID = "https://y.qq.com/n/ryqq_v2/songDetail/liked123"

    func owner(_ avatar: String = "current123") -> String {
      """
      <div class="mod_profile"><h1 class="profile__name">同名用户</h1>
        <img class="profile__cover" src="https://thirdqq.qlogo.cn/g?b=oidb&amp;k=\(avatar)&amp;s=100" width="80" height="80">
        <a class="sprite btn_unlock">锁定</a>
      </div>
      """ + qqFixtureIdentity(name: "同名用户")
    }
    let playlist = """
      <div class="mod_playlist"><h3 class="playlist__title"><a href="\(playlistID)">本人歌单</a></h3></div>
      """
    let song = """
      <div class="mod_songlist"><div class="songlist__item">
        <span class="songlist__songname_txt"><a href="\(favoriteID)">本人喜欢</a></span>
      </div></div>
      """
    let unrelatedSong = song.replacingOccurrences(of: "liked123", with: "unrelated")
    func favoritePage(_ body: String) -> String {
      """
      <main class="main--profile">
        <div class="profile_nav mod_tab"><a class="mod_tab__item mod_tab__current" data-tab="like" href="\(base)/like/song">我喜欢</a></div>
        <div id="like_box">
          <div class="mod_tab"><a class="mod_tab__item mod_tab__current" data-tab="like_song" href="\(base)/like/song">歌曲</a></div>
          <div class="profile_cont">\(body)</div>
        </div>
        \(unrelatedSong)
      </main>
      """
    }
    func createPage(_ body: String) -> String {
      """
      <main class="main--profile">
        <div class="profile_nav mod_tab"><a class="mod_tab__item mod_tab__current" data-tab="create" href="\(base)/create">我创建的歌单</a></div>
        <div id="create_box">\(body)</div>
        <div id="like_box">\(playlist.replacingOccurrences(of: "/123", with: "/999"))</div>
        \(unrelatedSong)
      </main>
      """
    }
    let favoritePageReady = favoritePage("<div id='like_song_box'>\(song)</div>")
    let pendingFavorites = favoritePage("<div id='like_song_box' style='height:20px'></div>")
    var background = [OfflineWebView]()
    func start(_ fixtures: [URL: String], timeout: UInt64 = 2_000_000_000) -> SignIn {
      background.removeAll()
      let signIn = SignIn(loginTimeout: 5_000_000_000, libraryTimeout: 2_000_000_000,
                          supplementTimeout: timeout) { configuration in
        let offline = OfflineWebView(frame: view.frame, configuration: configuration)
        offline.fixtures = fixtures
        background.append(offline)
        return offline
      }
      signIn.didCommit(callback)
      signIn.didCommit(view.url)
      return signIn
    }
    func ids(_ value: [String: Any], _ key: String) -> [String]? {
      (value[key] as? [[String: String]])?.compactMap { $0["id"] }
    }
    func checkViews(_ expected: Set<URL>) throws {
      let requests = background.flatMap(\.requests)
      try expect(Set(requests) == expected && requests.count == expected.count,
        "Each missing fixed profile page must be requested once")
      try expect(background.allSatisfy { $0.stops == 1 && $0.navigationDelegate == nil },
        "The one-shot supplemental browser did not release navigation")
    }

    let revision = UUID()
    try await view.show(created.absoluteString, owner() + createPage(playlist))
    let ready = start([favorites: owner() + favoritePageReady])
    let combined = try await ready.snapshot(view, revision: { revision })
    try expect(combined.revision == revision && combined.value["state"] as? String == "signedIn"
      && combined.value["showsFavorites"] as? Bool == true && ids(combined.value, "tracks") == [favoriteID]
      && ids(combined.value, "playlists") == [playlistID], "Ready supplement did not merge only the owned rows")
    try expect(view.url == created && combined.value["qqAvatar"] == nil, "Supplement changed the panel or exported identity")
    try checkViews([favorites])

    try await view.show(favorites.absoluteString, owner() + favoritePageReady)
    let delayedPlaylist = createPage("<p>加载中</p>") + """
      <script>setTimeout(() => { document.querySelector('#create_box').innerHTML = `\(playlist)`; }, 600)</script>
      """
    let delayed = start([created: owner() + delayedPlaylist])
    let afterHydration = try await delayed.snapshot(view, revision: { revision }).value
    try expect(afterHydration["showsFavorites"] as? Bool == true && ids(afterHydration, "tracks") == [favoriteID]
      && ids(afterHydration, "playlists") == [playlistID], "Supplement missed asynchronously rendered playlists")
    try checkViews([created])

    try await view.show(root.absoluteString, owner() + """
      <div class='mod_tab'><a class='mod_tab__item'>我创建的歌单</a></div><main>\(unrelatedSong)</main>
      """)
    let differentAccount = start([favorites: owner("different123") + favoritePageReady, created: owner() + createPage(playlist)])
    let rejected = try await differentAccount.snapshot(view, revision: { revision }).value
    try expect(rejected["showsFavorites"] as? Bool == false && ids(rejected, "playlists") == [playlistID]
      && ids(rejected, "tracks") == ["https://y.qq.com/n/ryqq_v2/songDetail/unrelated"],
      "Merged favorites of a different account with the same nickname")
    try checkViews([favorites, created])

    try await view.show(created.absoluteString, owner() + createPage(playlist))
    let incomplete = start([favorites: owner() + pendingFavorites], timeout: 800_000_000)
    let partial = try await incomplete.snapshot(view, revision: { revision }).value
    try expect(partial["state"] as? String == "signedIn" && partial["showsFavorites"] as? Bool == false
      && ids(partial, "playlists") == [playlistID], "Unreadable favorites discarded the trusted playlist")
    try checkViews([favorites])

    let empty = start([favorites: owner() + favoritePage("<div id='cgi_none_box'>暂无歌曲</div>")])
    let checkedEmpty = try await empty.snapshot(view, revision: { revision }).value
    try expect(checkedEmpty["showsFavorites"] as? Bool == true && ids(checkedEmpty, "tracks") == [],
      "Confirmed empty favorites retained ordinary playlist tracks")
    try checkViews([favorites])

    let delayedFavorite = pendingFavorites + """
      <script>setTimeout(() => { document.querySelector('#like_song_box').innerHTML = `\(song)`; }, 500)</script>
      """
    let changed = start([favorites: owner() + delayedFavorite])
    let changedOperation = Task { try await changed.snapshot(view, revision: { revision }) }
    defer { changedOperation.cancel() }
    for _ in 0..<40 {
      if !background.isEmpty { break }
      try await Task.sleep(nanoseconds: 25_000_000)
    }
    try expect(!background.isEmpty, "Account change fixture never started reading the supplement")
    _ = try await view.evaluateJavaScript("document.querySelector('.profile__cover').src = 'https://thirdqq.qlogo.cn/g?b=oidb&k=different123&s=100'")
    do {
      _ = try await changedOperation.value
      throw CheckFailure("The landing page changed account without changing URL and returned a stale snapshot")
    } catch let error as AccountFailure {
      try expect(error.code == "web_changed", "Wrong error for a changed landing account")
    }
    try checkViews([favorites])
    try await view.show(favorites.absoluteString, owner() + favoritePageReady)
    try await view.show(created.absoluteString, owner() + createPage(playlist))

    for manuallyLeft in [false, true] {
      let signIn = start([favorites: owner() + pendingFavorites])
      let operation = Task { try await signIn.snapshot(view, revision: { revision }) }
      defer { operation.cancel() }
      for _ in 0..<40 {
        if !background.isEmpty { break }
        try await Task.sleep(nanoseconds: 25_000_000)
      }
      try expect(!background.isEmpty, "Cancellation fixture never started reading the supplement")
      if manuallyLeft { signIn.navigationChanged(leavingProfile: true) } else { operation.cancel() }
      do {
        _ = try await operation.value
        throw CheckFailure("An interrupted supplement returned a stale snapshot")
      } catch let error as AccountFailure where manuallyLeft && error.code == "web_changed" {
      } catch is CancellationError where !manuallyLeft {}
      try checkViews([favorites])
    }
  }

  private static func qqCurrentWebsiteIdentity(_ view: OfflineWebView) async throws {
    typealias Reader = AccountSiteReader
    let fixture = #"""
    <div class="mod_profile"><h1 class="profile__name">旧页面昵称</h1>
      <a class="sprite btn_unlock">锁定</a>
    </div>
    <main><div class="mod_playlist"><h3 class="playlist__title">
      <a href="/n/ryqq_v2/playlist/765">旧页面歌单</a>
    </h3></div></main>
    <script>
      window.fixture = { uin: 12345678, mode: 'modern', count: 0, legacyCount: 0,
        rpc: async ({ module, method, param }) => {
          if (method === 'uniform_get_Dissinfo' && param.disstid === 1000 && param.ctx === 1) {
            return [{code: 0, data: { dirinfo: { id: 1000, owndir: 1 }, total_song_num: 1,
              songlist: [{mid: 'testSong', title: '样本喜欢歌曲'}] }}];
          }
          if (module !== 'music.UserInfo.userInfoServer' || method !== 'GetLoginUserInfo') throw Error('Unexpected request');
          fixture.count++;
          if (fixture.mode === 'expired') throw {code: 401, private: 'synthetic-private'};
          if (fixture.mode === 'forbidden') return [{code: 0, data: {subcode: 104003, private: 'synthetic-private'}}];
          if (fixture.mode === 'pending') return [{code: 1000}];
          if (fixture.mode === 'missing' || fixture.mode === 'legacy') return [{code: 0, data: {info: {}}}];
          if (fixture.mode === 'noResponse') throw Error('synthetic-private');
          if (fixture.mode === 'encrypted') return [{code: 0, data: {info: {
            nick: '官网曲库昵称', encrypt_uin: 'fixtureAccount', avatar: 'https://y.gtimg.cn/placeholder.png',
          }}}];
          return [{code: '0', data: {code: 0, data: {info: {
            nick: '服务端昵称', uin: String(fixture.uin), headurl: '//y.gtimg.cn/placeholder.png',
          }}}}];
        },
        legacy: async ({url, data}) => {
          fixture.legacyCount++;
          if (url !== 'https://c.y.qq.com/rsc/fcgi-bin/fcg_get_profile_homepage.fcg' || data.ct !== 24
              || data.userid !== 0 || data.hostUin !== 0 || data.needNewCode !== 0
              || Number(data.loginUin) !== fixture.uin) throw Error('Wrong profile protocol');
          if (fixture.mode === 'missing') return {code: 0, data: {creator: {nick: '仅有名字'}, mymusic: []}};
          if (fixture.mode === 'noResponse') throw Error('synthetic-private');
          if (fixture.mode === 'pending') return {code: 1000, subcode: 1000, data: {}};
          if (fixture.mode === 'legacy') {
            await new Promise(resolve => setTimeout(resolve, 2250));
          }
          return {code: '0', subcode: 0, data: {data: {creator: {nick: '官网曲库昵称', encrypt_uin: 'fixtureAccount'},
            mymusic: [{id: '1000', type: '1', num0: 1}] }}};
        },
      };
    """# + qqFixtureRuntime + "</script>"
    let favoritesURL = qqLibrary + "/like/song"
    let revision = UUID()
    func verify(_ timeout: UInt64 = 4_500_000_000) async throws -> Reader.QQSignInResult {
      let signIn = Reader.QQSignIn(loginTimeout: timeout, libraryTimeout: timeout)
      signIn.didCommit(URL(string: "https://y.qq.com/portal/wx_redirect.html"))
      signIn.didCommit(view.url)
      return try await signIn.snapshot(view, revision: { revision })
    }

    try await view.show(favoritesURL, fixture)
    let current = try await verify()
    try expect(current.value["name"] as? String == "服务端昵称" && current.library != nil
      && (current.value["playlists"] as? [[String: String]])?.isEmpty == true
      && current.value["qqAccountKey"] == nil && current.value["qqAvatar"] == nil,
      "Current self RPC did not replace unbound DOM evidence with a usable, redacted account")
    let noLegacyCall = try await view.evaluateJavaScript("fixture.legacyCount === 0") as? Bool
    try expect(noLegacyCall == true, "Verified current self RPC depended on the legacy profile endpoint")
    _ = try await view.evaluateJavaScript("fixture.mode = 'legacy'; void 0")
    let slow = try await verify()
    try expect(slow.value["name"] as? String == "官网曲库昵称", "Slow official homepage did not bind a sparse creator")
    guard let library = slow.library else { throw CheckFailure("Sparse creator did not retain a library") }
    _ = try await view.evaluateJavaScript("fixture.mode = 'legacy-ready'; void 0")
    let request = try Reader.QQPageRequest(["provider": "qq", "section": "favorites", "offset": 0, "limit": 1])
    let favorites = try await library.page(request, in: view)
    try expect((favorites["items"] as? [[String: String]])?.first?["id"] == "https://y.qq.com/n/ryqq_v2/songDetail/testSong",
      "Authenticated nested homepage did not preserve favorites ownership")
    _ = try await view.evaluateJavaScript("fixture.mode = 'pending'; setTimeout(() => fixture.mode = 'modern', 750); void 0")
    let recovered = try await verify()
    try expect(recovered.library != nil, "The same callback could not continue after the website session became ready")

    _ = try await view.evaluateJavaScript("fixture.mode = 'encrypted'; fixture.uin = 0; void 0")
    let encryptedOnly = try await verify()
    guard let encryptedLibrary = encryptedOnly.library else { throw CheckFailure("Encrypted self RPC did not bind a library") }
    _ = try await view.evaluateJavaScript("fixture.mode = 'modern'; fixture.uin = 12345678; void 0")
    let enriched = try await encryptedLibrary.page(request, in: view)
    try expect((enriched["items"] as? [[String: String]])?.count == 1,
      "Learning the numeric UIN invalidated an already verified encrypted UIN")

    for (mode, message, terminal) in [
      ("missing", "已返回 QQ 音乐，官网本人资料缺少核验字段", false),
      ("noResponse", "已返回 QQ 音乐，官网本人资料接口未响应", false),
      ("pending", "已返回 QQ 音乐，官网会话尚未就绪", false),
      ("expired", "已返回 QQ 音乐，官网会话已失效", true),
      ("forbidden", "已返回 QQ 音乐，官网拒绝读取本人资料", true),
    ] {
      _ = try await view.evaluateJavaScript("fixture.mode = '\(mode)'; fixture.count = 0; fixture.legacyCount = 0; void 0")
      do {
        _ = try await verify(850_000_000)
        throw CheckFailure("Unverified QQ account succeeded in \(mode) phase")
      } catch let failure as AccountFailure {
        try expect(failure.code == "timeout" && failure.message == message, "Wrong redacted QQ error phase for \(mode)")
      }
      let attempts = try await view.evaluateJavaScript("fixture.count") as? Int ?? 0
      try expect(terminal ? attempts == 1 : attempts > 1, "QQ retry policy did not match \(mode) phase")
    }
    print("PASS: current QQ self RPC, slow official homepage with sparse creator, bounded readiness, and redacted error phases")
  }

  private static func qqLibraryPaging(_ view: OfflineWebView) async throws {
    typealias Reader = AccountSiteReader
    let fixture = #"""
    <div class="mod_loading">加载中</div>
    <script>
    window.fixture = { calls: [], deny: "", owner: "current123", uin: "12345678", daily: "today", stream: "full" };
    const state = window.fixture;
    const portrait = key => "https://thirdqq.qlogo.cn/g?b=oidb&k=" + key + "&s=100";
    const span = (total, start, size, each) => Array.from({ length: Math.max(0, Math.min(size, total - start)) },
      (_, index) => each(start + index));
    const songs = (prefix, start, size, total) => span(total, start, size, index => ({
      mid: prefix + index, title: "歌曲 " + index, singer: [{ name: "艺人" }], album: { mid: "album01", name: "样本专辑" }, interval: 187,
    }));
    const playlist = (base, index) => ({
      dissid: base + index, dissname: "歌单 " + index, songnum: index + 1,
      logo: "//qpic.y.qq.com/music/cover/fixture.jpg?n=1",
    });
    setTimeout(() => {
      const require = () => {};
      require.p = "/ryqq/";
      require.m = { 89: function() {
        return ["//u.y.qq.com/cgi-bin/musicu.fcg", "withCredentials"];
      } };
      require.c = { 89: { exports: {
        c: async ({ url, data }) => {
          state.calls.push([url, data]);
          if (url.endsWith("homepage.fcg") && data.userid === 0) return {
            code: state.owner === "expired" ? 1000 : 0,
            data: { creator: { uin: state.uin, encrypt_uin: "fixtureAccount", nick: "官网样本",
              headpic: state.owner === "generic" ? "//y.gtimg.cn/placeholder.png" : portrait(state.owner) },
              mymusic: [{ id: 1000, type: 1, num0: 137 }] },
          };
          if (data.hostuin !== "12345678" && data.userid !== "12345678") throw Error("Unexpected owner");
          if (url.endsWith("fcg_user_created_diss")) return {
            code: 0, data: { totoal: 105, encrypt_uin: "fixtureAccount",
              disslist: span(105, data.sin, data.size, index => playlist(2000, index)) },
          };
          if (url.endsWith("fcg_get_profile_order_asset.fcg") && data.reqtype === 3) return {
            code: 0, data: { totaldiss: 32, cdlist: span(32, data.sin, data.ein - data.sin, index => playlist(3000, index)) },
          };
          throw Error("Unexpected legacy request");
        },
        k: { getUin: () => state.uin, isLogin: () => state.stream !== "signedOut" },
        j: () => ({ request: async requests => {
          const [{ module, method, param }] = requests;
          state.calls.push([method, param]);
          if (method === "GetLoginUserInfo") {
            if (module !== "music.UserInfo.userInfoServer") throw Error("Unexpected self RPC");
            return [{ code: state.owner === "expired" ? 1000 : 0,
              data: { info: { uin: state.uin, nick: "官网样本", encrypt_uin: "fixtureAccount",
                headpic: state.owner === "generic" ? "//y.gtimg.cn/placeholder.png" : portrait(state.owner) } } }];
          }
          if (method === "uniform_get_Dissinfo") {
            if (state.delay) await new Promise(resolve => setTimeout(resolve, 200));
            const id = param.disstid;
            if (state.deny === "malformed") return [{ code: 0, data: { dirinfo: { id }, total_song_num: 120 } }];
            if (state.deny === "forbidden") return [{ code: 4000 }];
            const total = id === 1000 ? 137 : id === 5000 ? 30 : 110;
            return [{ code: 0, data: {
              dirinfo: { id: state.deny === "different" ? id + 1 : id,
                owndir: id === 1000 && state.deny !== "owner" ? 1 : 0,
                dir_show: state.deny === "private" ? 2 : 0 },
              total_song_num: total,
              songlist: songs(id === 1000 ? "favorite" : id === 5000 ? "daily" : "detail", param.song_begin, param.song_num, total),
            } }];
          }
          if (method === "get_recommend_feed") return [{ code: 0, data: {
            retcode: 0, v_shelf: [{ v_niche: [{ v_card: [{
              id: 5000, subtype: state.daily === "featured" ? 999 : 510,
              time: Math.floor(Date.now() / 1000) - (state.daily === "old" ? 172800 : 0),
            }] }] }],
          } }];
          if (method === "get_song_detail_yqq") return [{ code: 0, data: { track_info: {
            mid: state.stream === "differentTrack" ? "otherTrack" : "favorite0", id: 81,
            type: state.stream === "typed" ? "13" : 0,
            file: { media_mid: state.stream === "missingMedia" ? "" : "media01",
              size_128mp3: state.stream === "typed" ? 0 : 4317292 },
          } } }];
          if (method === "GetPlaylistByUin") {
            if (module !== "music.musicasset.PlaylistBaseRead" ||
                param.uin !== "12345678" || param.bWithoutStatus !== false) {
              throw Error("Unexpected favorite directory lookup");
            }
            return [{ code: 0, data: { v_playlist: [{ tid: 1000, dirId: 218 }] } }];
          }
          if (method === "AddSonglist" || method === "DelSonglist") {
            const song = param.v_songInfo?.[0];
            if (module !== "music.musicasset.PlaylistDetailWrite" || param.dirId !== 218 ||
                param.v_songInfo?.length !== 1 || song?.songId !== 81 || song.songType !== 0) {
              throw Error("Unexpected favorite write");
            }
            state.liked = method === "AddSonglist";
            return [{ code: 0 }];
          }
          if (method === "CgiGetVkey") {
            const mode = state.stream;
            const dispatch = requests[1];
            const file = "M500media01.mp3";
            if (module !== "vkey.GetVkeyServer" || param.uin !== state.uin || param.loginflag !== 1
                || param.platform !== "20" || param.songmid.join() !== "favorite0"
                || param.songtype.length !== 1 || param.songtype[0] !== (mode === "typed" ? 13 : 0)
                || param.filename.join() !== file || !/^\d{10}$/.test(param.guid) || requests.length !== 2
                || dispatch?.module !== "CDN.SrfCdnDispatchServer" || dispatch.method !== "GetCdnDispatch"
                || dispatch.param.guid !== param.guid || dispatch.param.userip !== "" || dispatch.param.calltype !== 0) {
              throw Error("Unexpected authorized player and CDN request");
            }
            if (mode === "topDenied") throw { code: 403 };
            const qualified = ["absolute", "foreign"].includes(mode)
              ? (mode === "absolute" ? "https://dl.stream.qqmusic.qq.com/" : "https://example.invalid/") : "";
            const path = mode === "trial" ? "RS02media01.mp3" : mode === "defaultFormat" ? "C400media01.m4a"
              : mode === "foreignFile" ? "M500otherMedia.mp3" : file;
            const queryExtra = {
              token: "&authst=synthetic",
              duplicate: "&vkey=synthetic",
              source: "&uin=&fromtag=66&src=M500001TestMedia01.mp3",
              foreignSource: "&src=https://example.invalid/M500001TestMedia01.mp3",
              duplicateSource: "&src=M500001TestMedia01.mp3&src=M500001TestMedia01.mp3",
            }[mode] ?? "";
            const purl = qualified + path + "?vkey=synthetic&guid=" + (mode === "wrongGuid" ? "1" : param.guid)
              + queryExtra;
            const item = {
              songmid: mode === "foreignGrant" ? "otherTrack" : "favorite0",
              result: mode === "noStandard" ? 104003 : mode === "denied" ? 403 : 0,
              subcode: mode === "echo" || mode === "foreignFile" ? 1 : 0,
              filename: mode === "missingFilename" ? undefined : mode === "echo" ? "M500media01media01.mp3" : file,
              vkey: "synthetic", ekey: mode === "drm" ? "synthetic" : "",
              pneed: ["paymentHint", "purchaseDenied"].includes(mode) ? 1 : 0,
              pneedbuy: mode === "purchaseDenied" ? 1 : 0,
              preview: mode === "previewFlag",
              purl: ["empty", "noStandard", "purchaseDenied"].includes(mode) ? "" : purl,
              opi30surl: mode === "previewAlias" ? purl : "RS02media01.mp3?vkey=synthetic",
            };
            const sip = ["dispatch", "badDispatch", "noTrustedRoot"].includes(mode)
              ? ["http://aqqmusic.tc.qq.com/", "http://sjy6.stream.qqmusic.qq.com/"]
              : ["https://ws.stream.qqmusic.qq.com/"];
            const dispatchSip = ["http://183.221.244.11/amobile.music.tc.qq.com/", "https://ws.stream.qqmusic.qq.com.attacker.invalid/"];
            if (mode !== "noTrustedRoot") dispatchSip.push("http://isure.stream.qqmusic.qq.com/");
            if (mode === "switchedDuringGrant") state.uin = "98765432";
            return [
              { code: mode === "rpcNoStandard" ? 104003 : 0, data: { sip, midurlinfo: [item] } },
              { code: mode === "badDispatch" ? 4000 : 0, data: { sip: dispatchSip } },
            ];
          }
          throw Error("Unexpected RPC");
        } }),
      } } };
      const queue = [];
      queue.push = entry => {
        Object.assign(require.m, entry[1]);
        for (const [id] of entry[2]) entry[1][id](null, {}, require);
        return Array.prototype.push.call(queue, entry);
      };
      window.webpackJsonp = queue;
    }, 220);
    </script>
    """#
    let favoritesURL = qqLibrary + "/like/song"
    try await view.show(favoritesURL, fixture)
    view.backgroundLoading = true
    defer { view.backgroundLoading = false }
    let signIn = Reader.QQSignIn(loginTimeout: 5_000_000_000, libraryTimeout: 4_000_000_000)
    let revision = UUID()
    signIn.didCommit(URL(string: "https://y.qq.com/portal/wx_redirect.html"))
    signIn.didCommit(view.url)
    let confirmed = try await signIn.snapshot(view, revision: { revision })
    try expect(view.isLoading && confirmed.value["state"] as? String == "signedIn"
      && confirmed.value["name"] as? String == "官网样本" && confirmed.value["qqAvatar"] == nil
      && confirmed.value["qqAccountKey"] == nil,
      "The official self response did not verify login during main-page loading")
    guard let library = confirmed.library else { throw CheckFailure("Verified QQ library was absent") }

    func page(
      _ section: String, _ offset: Int, _ limit: Int, playlistID: String? = nil
    ) async throws -> (items: [[String: String]], next: Int?) {
      var arguments: [String: Any] = ["provider": "qq", "section": section, "offset": offset, "limit": limit]
      if let playlistID { arguments["playlistId"] = playlistID }
      let response = try await library.page(Reader.QQPageRequest(arguments), in: view)
      guard let items = response["items"] as? [[String: String]] else { throw CheckFailure("Missing page items") }
      return (items, response["nextOffset"] as? Int)
    }

    func expectError(_ code: String, _ operation: () async throws -> Void) async throws {
      do {
        try await operation()
        throw CheckFailure("Expected QQ error \(code)")
      } catch let failure as AccountFailure {
        try expect(failure.code == code, "Expected QQ error \(code), got \(failure.code)")
      }
    }

    let likesFirst = try await page("favorites", 0, 100)
    let likesSecond = try await page("favorites", 100, 20)
    let likesLast = try await page("favorites", 120, 20)
    try expect(likesFirst.items.count == 100 && likesFirst.next == 100 && likesSecond.next == 120
      && likesLast.items.count == 17 && likesLast.next == nil, "Favorite pages did not advance over 100 songs")
    try expect(likesSecond.items.first?["id"] == "https://y.qq.com/n/ryqq_v2/songDetail/favorite100"
      && likesSecond.items.first?["coverUrl"] == "https://y.gtimg.cn/music/photo_new/T002R300x300M000album01.jpg"
      && likesSecond.items.first?["album"] == "样本专辑"
      && likesSecond.items.first?["durationMs"] == "187000",
      "The second page reused earlier rows or lost the standard cover")
    let beyondLikes = try await page("favorites", 137, 10)
    try expect(beyondLikes.items.isEmpty && beyondLikes.next == nil, "A verified exhausted page returned a cursor")

    let savedID = "https://y.qq.com/n/ryqq_v2/playlist/3000"
    try await expectError("forbidden") { _ = try await page("tracks", 0, 20, playlistID: savedID) }
    let created = try await page("playlists", 0, 100)
    let merged = try await page("playlists", 100, 20)
    let saved = try await page("playlists", 120, 20)
    try expect(created.items.count == 100 && created.next == 100 && merged.next == 120
      && merged.items[4]["id"] == "https://y.qq.com/n/ryqq_v2/playlist/2104" && merged.items[5]["id"] == savedID
      && merged.items[5]["coverUrl"] == "https://qpic.y.qq.com/music/cover/fixture.jpg"
      && saved.items.count == 17 && saved.next == nil, "Created/saved pagination dropped or repeated a boundary item")
    let boundary = try await page("playlists", 100, 5)
    let afterBoundary = try await page("playlists", 105, 10)
    try expect(boundary.next == 105 && afterBoundary.items.first?["id"] == savedID,
      "An exact created/saved boundary failed to expose the next page")
    let detailFirst = try await page("tracks", 0, 100, playlistID: savedID)
    let detailLast = try await page("tracks", 100, 20, playlistID: savedID)
    try expect(detailFirst.next == 100 && detailLast.items.count == 10 && detailLast.next == nil,
      "Playlist detail failed to paginate beyond 100 songs")

    let daily = try await page("daily", 0, 20)
    let dailyLast = try await page("daily", 20, 20)
    try expect(daily.items.first?["id"]?.hasSuffix("/daily0") == true && daily.next == 20
      && dailyLast.items.count == 10 && dailyLast.next == nil, "Daily playlist or cursor was incorrect")
    _ = try await view.evaluateJavaScript("fixture.daily = 'featured'")
    try await expectError("unsupported") { _ = try await page("daily", 0, 20) }
    _ = try await view.evaluateJavaScript("fixture.daily = 'old'")
    try await expectError("unavailable") { _ = try await page("daily", 0, 20) }
    for (mode, code) in [("malformed", "unavailable"), ("different", "unavailable"),
                         ("forbidden", "forbidden"), ("private", "forbidden")] {
      _ = try await view.evaluateJavaScript("fixture.deny = '\(mode)'")
      try await expectError(code) { _ = try await page("tracks", 0, 20, playlistID: savedID) }
    }
    _ = try await view.evaluateJavaScript("fixture.deny = 'owner'")
    try await expectError("forbidden") { _ = try await page("favorites", 0, 20) }
    _ = try await view.evaluateJavaScript("fixture.deny = ''")

    func stream(_ trackID: String = "favorite0") async throws -> String {
      let request = try Reader.QQStreamRequest(["provider": "qq", "trackId": trackID])
      return try await library.stream(request, in: view)
    }

    for trackID in ["81", "favorite0", "https://y.qq.com/n/ryqq_v2/songDetail/favorite0"] {
      let uri = try await stream(trackID)
      try expect(uri.hasPrefix("https://ws.stream.qqmusic.qq.com/M500media01.mp3?vkey=synthetic&guid="),
        "Stream result did not use the authorized full standard file")
    }
    for liked in [true, false] {
      let favorite = try Reader.QQFavoriteRequest(
        ["provider": "qq", "trackId": "favorite0", "favorite": liked])
      try await library.setFavorite(favorite, in: view)
      let state = try await view.evaluateJavaScript("fixture.liked") as? Bool
      try expect(state == liked, "Verified QQ favorite write did not reach the owner's favorites")
    }
    for (mode, host) in [("echo", "ws"), ("missingFilename", "ws"), ("paymentHint", "ws"),
                         ("typed", "ws"), ("dispatch", "isure"), ("absolute", "dl")] {
      _ = try await view.evaluateJavaScript("fixture.stream = '\(mode)'")
      let uri = try await stream()
      try expect(uri.hasPrefix("https://\(host).stream.qqmusic.qq.com/M500media01.mp3?vkey=synthetic&guid="),
        "Stream fixture \(mode) lost its authorized HTTPS standard media")
    }
    _ = try await view.evaluateJavaScript("fixture.stream = 'source'")
    let sourceStream = try await stream()
    try expect(sourceStream.hasSuffix("&uin=&fromtag=66&src=M500001TestMedia01.mp3"),
      "Authorized source filename was rejected or modified")
    for (mode, code) in [
      ("trial", "stream_unsafe"), ("defaultFormat", "stream_unsafe"),
      ("previewAlias", "stream_not_authorized"), ("previewFlag", "stream_not_authorized"),
      ("foreign", "stream_unsafe"), ("token", "stream_unsafe"), ("duplicate", "stream_unsafe"),
      ("foreignSource", "stream_unsafe"), ("duplicateSource", "stream_unsafe"),
      ("drm", "stream_unsafe"), ("noTrustedRoot", "stream_unsafe"), ("badDispatch", "stream_unsafe"),
      ("foreignFile", "stream_invalid"), ("foreignGrant", "stream_invalid"), ("differentTrack", "stream_invalid"),
      ("wrongGuid", "stream_invalid"), ("missingMedia", "stream_missing"), ("empty", "stream_missing"),
      ("noStandard", "stream_missing"), ("rpcNoStandard", "stream_missing"),
      ("denied", "forbidden"), ("purchaseDenied", "stream_not_authorized"), ("topDenied", "forbidden"),
    ] {
      _ = try await view.evaluateJavaScript("fixture.stream = '\(mode)'")
      try await expectError(code) { _ = try await stream() }
      try expect(library.active, "Playback fixture \(mode) invalidated the verified library")
    }

    for bad: [String: Any] in [
      ["provider": "qq", "section": "daily", "offset": true, "limit": 20],
      ["provider": "qq", "section": "favorites", "offset": 0, "limit": 101],
      ["provider": "qq", "section": "tracks", "offset": 0, "limit": 20, "playlistId": savedID + "?id=5"],
    ] {
      try await expectError("invalid_arguments") { _ = try Reader.QQPageRequest(bad) }
    }
    _ = try await view.evaluateJavaScript("fixture.delay = true")
    let pending = Task { try await page("favorites", 0, 20) }
    try await Task.sleep(nanoseconds: 40_000_000)
    library.invalidate()
    try await expectError("web_changed") { _ = try await pending.value }
    try await expectError("web_changed") { _ = try await page("tracks", 0, 20, playlistID: savedID) }

    func newLibrary() async throws -> Reader.QQLibrary {
      let verification = Reader.QQSignIn(loginTimeout: 5_000_000_000, libraryTimeout: 3_000_000_000)
      verification.didCommit(URL(string: "https://y.qq.com/portal/wx_redirect.html"))
      verification.didCommit(view.url)
      let verified = try await verification.snapshot(view, revision: { revision })
      guard let result = verified.library else { throw CheckFailure("Could not verify replacement context") }
      return result
    }

    let signedOutLibrary = try await newLibrary()
    _ = try await view.evaluateJavaScript("fixture.stream = 'signedOut'; fixture.calls.length = 0; void 0")
    try await expectError("web_changed") {
      let request = try Reader.QQStreamRequest(["provider": "qq", "trackId": "favorite0"])
      _ = try await signedOutLibrary.stream(request, in: view)
    }
    let playerRequestedWhenSignedOut = try await view.evaluateJavaScript("fixture.calls.some(([method]) => method === 'CgiGetVkey')")
    try expect(!signedOutLibrary.active && playerRequestedWhenSignedOut as? Bool == false,
      "The website reported a signed-out player session but native playback still issued a grant request")
    let switchedLibrary = try await newLibrary()
    _ = try await view.evaluateJavaScript("fixture.stream = 'switchedDuringGrant'")
    try await expectError("web_changed") {
      let request = try Reader.QQStreamRequest(["provider": "qq", "trackId": "favorite0"])
      _ = try await switchedLibrary.stream(request, in: view)
    }
    try expect(!switchedLibrary.active, "A change of account left the authorized stream available")
    _ = try await view.evaluateJavaScript("fixture.stream = 'full'; fixture.uin = '12345678'; void 0")

    for owner in ["different123", "expired"] {
      _ = try await view.evaluateJavaScript("fixture.owner = 'current123'")
      let current = try await newLibrary()
      _ = try await view.evaluateJavaScript("fixture.owner = '\(owner)'")
      try await expectError("web_changed") {
        _ = try await current.page(Reader.QQPageRequest([
          "provider": "qq", "section": "favorites", "offset": 0, "limit": 20,
        ]), in: view)
      }
      try expect(!current.active, "An expired or switched account left a reusable native context")
    }

    view.backgroundLoading = false
    try await view.show(qqLibrary, fixture + #"""
      <div class="mod_profile"><h1 class="profile__name">旧页面用户</h1></div>
      <div class="mod_tab"><a class="mod_tab__item">我创建的歌单</a></div>
      <main><div class="mod_playlist"><h3 class="playlist__title"><a href="/n/ryqq_v2/playlist/765">旧页面歌单</a></h3></div></main>
      <script>document.querySelector(".mod_loading").remove()</script>
      """#)
    view.backgroundLoading = true
    _ = try await view.evaluateJavaScript("fixture.owner = 'expired'; setTimeout(() => fixture.owner = 'generic', 480); void 0")
    let rootSignIn = Reader.QQSignIn(loginTimeout: 5_000_000_000, libraryTimeout: 3_000_000_000)
    rootSignIn.didCommit(URL(string: "https://y.qq.com/portal/wx_redirect.html"))
    rootSignIn.didCommit(view.url)
    let rootResult = try await rootSignIn.snapshot(view, revision: { revision })
    try expect(rootResult.value["name"] as? String == "官网样本"
      && (rootResult.value["playlists"] as? [[String: String]])?.isEmpty == true,
      "Official verification merged unbound DOM rows from a different account")
    guard let rootLibrary = rootResult.library else { throw CheckFailure("Missing verified generic-profile library") }
    _ = try await view.evaluateJavaScript("history.replaceState(null, '', location.pathname + '/like/song'); void 0")
    let favoriteRequest = try Reader.QQPageRequest(["provider": "qq", "section": "favorites", "offset": 0, "limit": 20])
    let afterRedirect = try await rootLibrary.page(favoriteRequest, in: view)
    try expect(afterRedirect["nextOffset"] as? Int == 20, "Default QQ profile SPA redirect lost a verified library")
    _ = try await view.evaluateJavaScript("fixture.uin = '98765432'")
    try await expectError("web_changed") { _ = try await rootLibrary.page(favoriteRequest, in: view) }
    try expect(!rootLibrary.active, "Changing the verified account with a generic avatar left the session usable")
  }

  private static func kugou(_ view: OfflineWebView) async throws {
    let signedIn = """
      <header class="cmhead1"><div class="_userinfoBox"><span class="cmhead1_sp1">酷狗样本</span>
        <a class="_logout" style="display:none" href="/newuc/login/outlogin">退出登录</a>
      </div></header>
      """
    let links = """
      <main><section aria-label="我的歌单"><a href="/songlist/gcid_sample/">收藏歌单</a></section>
        <section aria-label="我的收藏"><a href="/mixsong/glj119e9.html">收藏曲目</a></section>
        <aside><a href="/songlist/gcid_another/">推荐歌单</a></aside></main>
      """
    try await view.show("https://www.kugou.com/newuc/user/uc/type=edit", signedIn + links)
    _ = try await read(view, "kugou", "signedIn",
      playlists: ["https://www.kugou.com/songlist/gcid_sample/"], tracks: ["https://www.kugou.com/mixsong/glj119e9.html"])
    try await view.show("https://www.kugou.com/", signedIn + links)
    _ = try await read(view, "kugou", "signedIn")
    try await view.show("https://www.kugou.com/", """
      <header class="cmhead1"><div class="_login">登录</div>
      <div class="_userinfoBox" hidden><span class="cmhead1_sp1"></span><a class="_logout">退出登录</a></div></header>
      """ + links)
    _ = try await read(view, "kugou", "signedOut")
  }

  private static func apple(_ view: OfflineWebView) async throws {
    let account = """
      <nav data-testid="navigation-content">
        <div data-testid="auth-content"><span data-testid="account-menu-trigger">账号</span></div>
      </nav>
      """
    let tracks = """
      <main>
        <div class="songs-list-row">
          <a href="/us/album/title/123?i=456&l=en">曲目</a><div class="songs-list-row__by-line">艺人</div>
        </div>
        <aside class="songs-list-row"><a href="/us/song/999">推荐曲目</a></aside>
      </main>
      """
    try await view.show("https://music.apple.com/library/recently-added", account + tracks)
    _ = try await read(view, "apple", "unknown")
    try await view.show("https://music.apple.com/library/songs", """
      <nav data-testid="navigation-content"><a href="/library/songs">Songs</a></nav>
      """ + tracks)
    _ = try await read(view, "apple", "unknown")
    let signedIn = """
      <nav data-testid="navigation-content">
        <a href="/library/recently-added">最近添加</a>
        <a href="/library/playlist/p.example">自建歌单</a>
        <a href="/us/playlist/pl.public">推荐歌单</a>
      </nav>
      """
    try await view.show("https://music.apple.com/library/songs", signedIn + tracks)
    _ = try await read(view, "apple", "signedIn",
      playlists: ["https://music.apple.com/library/playlist/p.example"], tracks: ["https://music.apple.com/us/song/456"])
    try await view.show("https://music.apple.com/us/home", """
      <div data-testid="auth-content"><button>Sign In</button></div>
      """ + tracks)
    _ = try await read(view, "apple", "signedOut")
    try await view.show("https://music.apple.com/library/recently-added", """
      <nav data-testid="navigation-content">
        <a href="/library/recently-added">Recently Added</a><button aria-label="New Playlist">+</button>
      </nav>
      """)
    _ = try await read(view, "apple", "signedIn")
  }

  private static func foreignPage(_ view: OfflineWebView) async throws {
    try await view.show("https://idmsa.apple.com/", "<div data-testid='auth-content'><button>Sign In</button></div>")
    _ = try await read(view, "apple", "unknown")
    _ = try await read(view, "qq", "unknown")
    let previous = view.requested
    try expect((try? AccountSiteReader.open(view, provider: "qq", destination: "library")) == nil,
      "Opened a different provider in the current session")
    try expect(view.requested == previous, "Provider mismatch attempted a navigation")
  }

  private static func read(
    _ view: OfflineWebView, _ site: String, _ state: String,
    playlists: [String] = [], tracks: [String] = [], showsFavorites: Bool = false
  ) async throws -> [String: Any] {
    let value = try await AccountSiteReader.snapshot(view, provider: site)
    try expect(value["state"] as? String == state, "\(site) expected \(state), got \(value)")
    try expect((value["playlists"] as? [[String: String]])?.compactMap { $0["id"] } == playlists,
      "\(site) unexpected playlists: \(value)")
    try expect((value["tracks"] as? [[String: String]])?.compactMap { $0["id"] } == tracks,
      "\(site) unexpected tracks: \(value)")
    try expect(value["showsFavorites"] as? Bool == showsFavorites, "\(site) unexpected favorites flag: \(value)")
    try expect(value["name"] is String && value["message"] is String, "\(site) incomplete response: \(value)")
    return value
  }
}
