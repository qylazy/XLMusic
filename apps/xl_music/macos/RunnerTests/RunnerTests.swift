import Foundation
import Security
import Testing
@testable import XLMusic

struct RunnerTests {
  @Test
  func isolatesKeychainEntries() {
    let providers = AccountProvider.allCases
    let queries = providers.map { AccountKeychain.query(for: $0) }
    #expect(queries.compactMap { $0[kSecAttrAccount as String] as? String } == providers.map(\.rawValue))
    #expect(Set(providers.map(\.rawValue)).count == providers.count)
    for query in queries {
      #expect(query[kSecAttrService as String] as? String == "com.xinglanzhenke.xlmusic.accounts")
      #expect(query[kSecClass as String] as? String == (kSecClassGenericPassword as String))
      #expect(query[kSecAttrSynchronizable as String] as? Bool == false)
      #expect(query[kSecUseDataProtectionKeychain as String] as? Bool == true)
    }
  }

  @Test
  func isolatesOfficialWebsites() throws {
    let sites = AccountProvider.allCases.compactMap(\.website)
    #expect(sites.count == 4)
    #expect(Set(sites.map(\.storeID)).count == sites.count)
    #expect(AccountProvider.spotify.website == nil)
    #expect(AccountProvider.soda.website == nil)
    let site = try #require(AccountProvider.netease.website)
    for other in sites where other.storeID != site.storeID {
      #expect(!site.allows(other.entryURL))
    }
    #expect(site.allows(site.entryURL))
    #expect(site.allows(URL(string: "https://reg.163.com/")))
    for candidate in [
      "http://music.163.com/",
      "https://music.163.com:444/",
      "https://music.163.com.example.com/",
      "https://music.163.com@example.com/",
      "https://example.com@music.163.com/",
      "https://%6dusic.163.com/",
      "javascript:alert(1)",
      "file:///tmp/data",
      "about:blank",
    ] {
      #expect(!site.allows(URL(string: candidate)))
    }
  }

  @Test
  func restrictsOfficialNavigationInAllFrames() throws {
    let sites: [(AccountProvider, String)] = [
      (.netease, "dl2.reg.163.com"), (.qq, "ssl.xui.ptlogin2.qq.com"),
      (.kugou, "m.kugou.com"), (.apple, "idmsa.apple.com"),
    ]
    for (provider, host) in sites {
      let site = try #require(provider.website)
      for isSubframe in [true, false] {
        #expect(site.allowsNavigation(to: URL(string: "https://\(host)/"), isSubframe: isSubframe))
        #expect(!site.allowsNavigation(to: URL(string: "https://\(host).example.test/"), isSubframe: isSubframe))
        #expect(!site.allowsNavigation(to: URL(string: "https://example.test/"), isSubframe: isSubframe))
        #expect(!site.allowsNavigation(to: URL(string: "file:///tmp/file"), isSubframe: isSubframe))
      }
      for page in ["about:blank", "about:srcdoc"] {
        #expect(site.allowsNavigation(to: URL(string: page), isSubframe: true))
        #expect(!site.allowsNavigation(to: URL(string: page), isSubframe: false))
      }
    }
  }

  @Test
  func restrictsSpotifyBrowserDestinations() {
    let spotify = AccountProvider.spotify
    let management = "https://www.spotify.com/account/apps/"
    #expect(spotify.externalURL(management) != nil)
    #expect(AccountProvider.qq.externalURL(management) == nil)
    let goodCallback = "redirect_uri=http%3A%2F%2F127.0.0.1%3A54321%2Fcallback"
    #expect(spotify.externalURL("https://accounts.spotify.com/authorize?\(goodCallback)") != nil)

    for hostAndPath in [
      "https://accounts.spotify.com.example.com/authorize",
      "https://example.com@accounts.spotify.com/authorize",
      "http://accounts.spotify.com/authorize",
      "https://accounts.spotify.com:444/authorize",
      "https://accounts.spotify.com/%61uthorize",
      "https://accounts.spotify.com/authorize/another",
      "https://www.spotify.com/account/apps/another",
    ] {
      #expect(spotify.externalURL("\(hostAndPath)?\(goodCallback)") == nil)
    }
    let authorize = "https://accounts.spotify.com/authorize"
    #expect(spotify.externalURL(authorize) == nil)
    #expect(spotify.externalURL("\(authorize)?\(goodCallback)&\(goodCallback)") == nil)
    for callback in [
      "http%3A%2F%2Flocalhost%3A54321%2Fcallback",
      "https%3A%2F%2Fexample.com%3A54321%2Fcallback",
      "http%3A%2F%2F127.0.0.1.example.com%3A54321%2Fcallback",
      "http%3A%2F%2F127.0.0.1%2Fcallback",
      "http%3A%2F%2F127.0.0.1%3A0%2Fcallback",
      "http%3A%2F%2Fuser%40127.0.0.1%3A54321%2Fcallback",
      "http%3A%2F%2F127.0.0.1%3A54321%2Fother",
      "http%3A%2F%2F127.0.0.1%3A54321%2Fcallback%3Fextra%3D1",
    ] {
      #expect(spotify.externalURL("\(authorize)?redirect_uri=\(callback)") == nil)
    }
  }

  @Test
  func validatesMusicPagination() throws {
    let page = try AccountPage(["offset": NSNumber(value: Int64(40)), "limit": 20])
    #expect(page.offset == 40)
    #expect(page.limit == 20)
    for arguments: [String: Any] in [
      [:], ["offset": -1, "limit": 10], ["offset": false, "limit": 10],
      ["offset": 0, "limit": 0], ["offset": 0, "limit": 101],
      ["offset": 0, "limit": 1.5], ["offset": Int.max, "limit": 100],
    ] {
      #expect(throws: AccountFailure.self) { try AccountPage(arguments) }
    }
  }
}

struct LibraryAccessTests {
  private enum TestFailure: Error { case denied }
  private static let key = "music-library.scopes.v1"

  @Test
  func failedSelectionPreservesPreviouslySavedBookmarks() throws {
    let suite = "XLMusic.LibraryAccessTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let saved = ["/original": Data([1])]
    defaults.set(saved, forKey: Self.key)
    let access = LibraryAccess(defaults: defaults, makeBookmark: { url in
      if url.path == "/denied" { throw TestFailure.denied }
      return Data([2])
    }, restore: { _ in nil })

    #expect(throws: TestFailure.denied) { try access.remember(["/original", "/new", "/denied"]) }
    #expect(throws: (any Error).self) { try access.remember(["relative"]) }
    #expect(defaults.dictionary(forKey: Self.key) as? [String: Data] == saved)

    try access.remember(["/new"])
    #expect(defaults.dictionary(forKey: Self.key) as? [String: Data] == ["/original": Data([1]), "/new": Data([2])])
  }

  @Test
  func launchRenewsStaleBookmarksAndPreservesOnFailure() throws {
    let suite = "XLMusic.LibraryAccessTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(["/original": Data([1]), "/stale": Data([2]), "/unresolved": Data([3]), "/valid": Data([4])],
                 forKey: Self.key)
    var renewed = Set<String>()
    var stopped = Set<String>()
    var access: LibraryAccess? = LibraryAccess(defaults: defaults, makeBookmark: { url in
      renewed.insert(url.path)
      if url.path == "/stale" { throw TestFailure.denied }
      return Data([9])
    }, restore: { data in
      let url: URL
      switch data.first {
      case 1: url = URL(fileURLWithPath: "/moved")
      case 2: url = URL(fileURLWithPath: "/stale")
      case 4: url = URL(fileURLWithPath: "/valid")
      default: throw TestFailure.denied
      }
      return LibraryAccess.Grant(url: url, stale: data.first != 4, stop: { _ = stopped.insert(url.path) })
    })

    #expect(renewed == ["/moved", "/stale"])
    #expect(stopped.isEmpty)
    #expect(defaults.dictionary(forKey: Self.key) as? [String: Data] == [
      "/original": Data([9]), "/stale": Data([2]), "/unresolved": Data([3]), "/valid": Data([4]),
    ])
    #expect(access != nil)
    access = nil
    #expect(stopped == ["/moved", "/stale", "/valid"])
  }
}
