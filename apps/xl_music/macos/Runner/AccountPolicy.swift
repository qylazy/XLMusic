import CoreFoundation
import Foundation
import Security

enum AccountProvider: String, CaseIterable {
  case apple, spotify, netease, qq, kugou, soda

  var website: AccountWebsite? {
    switch self {
    case .apple:
      return AccountWebsite(
        title: "Apple Music", host: "music.apple.com",
        additionalHosts: ["account.apple.com", "appleid.apple.com", "idmsa.apple.com"],
        storeID: UUID(uuidString: "CF4BAF11-0059-4EAD-9643-749912B77C50")!)
    case .netease:
      return AccountWebsite(
        title: "网易云音乐", host: "music.163.com",
        additionalHosts: [
          "y.music.163.com", "reg.163.com", "dl.reg.163.com", "dl2.reg.163.com",
          "passport.163.com", "ac.dun.163.com",
        ],
        storeID: UUID(uuidString: "32544A17-D4DE-4B26-80DC-DE1113CC610A")!)
    case .qq:
      return AccountWebsite(
        title: "QQ 音乐", host: "y.qq.com",
        additionalHosts: [
          "i.y.qq.com", "u.y.qq.com", "graph.qq.com", "ptlogin2.qq.com",
          "ui.ptlogin2.qq.com", "xui.ptlogin2.qq.com", "ssl.xui.ptlogin2.qq.com",
          "x.ptlogin2.qq.com", "ssl.ptlogin2.qq.com", "ssl.ptlogin2.graph.qq.com",
          "captcha.qq.com", "t.captcha.qq.com",
          "open.weixin.qq.com", "login.weixin.qq.com",
        ],
        storeID: UUID(uuidString: "A8B950A5-E0FE-4EBE-B622-0CD121CAF377")!)
    case .kugou:
      return AccountWebsite(
        title: "酷狗音乐", host: "www.kugou.com",
        additionalHosts: [
          "kugou.com", "m.kugou.com", "login.kugou.com", "login-user.kugou.com", "user.kugou.com",
        ],
        storeID: UUID(uuidString: "DE2CB60F-8DE8-411B-B82A-723F5D8B9D40")!)
    case .spotify, .soda:
      return nil
    }
  }

  func externalURL(_ rawURL: String) -> URL? {
    guard self == .spotify, let url = URL(string: rawURL),
          let components = trustedHTTPSComponents(url), components.fragment == nil else { return nil }
    switch (components.percentEncodedHost?.lowercased(), components.percentEncodedPath) {
    case ("developer.spotify.com", "/dashboard") where components.percentEncodedQuery == nil:
      return url
    case ("www.spotify.com", "/account/apps/") where components.percentEncodedQuery == nil:
      return url
    case ("accounts.spotify.com", "/authorize"):
      let redirects = components.queryItems?.filter { $0.name.lowercased() == "redirect_uri" }
      guard let redirects, redirects.count == 1, redirects[0].name == "redirect_uri",
            let redirect = redirects[0].value,
            let callback = URLComponents(string: redirect), callback.user == nil, callback.password == nil,
            callback.scheme == "http", callback.percentEncodedHost == "127.0.0.1",
            callback.percentEncodedPath == "/callback", callback.percentEncodedQuery == nil, callback.fragment == nil,
            let port = callback.port, (1...65535).contains(port) else { return nil }
      return url
    default:
      return nil
    }
  }
}

struct AccountWebsite {
  let title: String
  let host: String
  let additionalHosts: Set<String>
  // These identifiers remain stable across launches so a provider can reuse its own session.
  let storeID: UUID

  var entryURL: URL { URL(string: "https://\(host)/")! }

  func allows(_ url: URL?) -> Bool {
    guard let url, let components = trustedHTTPSComponents(url),
          let destination = components.percentEncodedHost?.lowercased() else { return false }
    return destination == host || additionalHosts.contains(destination)
  }

  func allowsNavigation(to url: URL?, isSubframe: Bool) -> Bool {
    if isSubframe, let address = url?.absoluteString, address == "about:blank" || address == "about:srcdoc" {
      return true
    }
    return allows(url)
  }
}

private func trustedHTTPSComponents(_ url: URL) -> URLComponents? {
  guard let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
        components.scheme?.lowercased() == "https", components.user == nil, components.password == nil,
        components.port == nil || components.port == 443 else { return nil }
  return components
}

struct AccountFailure: Error {
  let code: String
  let message: String

  static let invalidArguments = Self(code: "invalid_arguments", message: "账户请求参数无效")
  static let unsupported = Self(code: "unsupported", message: "此音乐平台不支持该账户操作")
  static let webClosed = Self(code: "web_closed", message: "请先打开该平台的官网窗口")
  static let webChanged = Self(code: "web_changed", message: "网页或同步请求已切换，请在当前页面重新同步")
  static let webClearing = Self(code: "busy", message: "正在清除该平台的网页会话")
  static let webClearFailed = Self(code: "web_clear_failed", message: "无法清除该平台的网页会话，请重试")
  static let webNavigateFailed = Self(code: "web_navigate_failed", message: "无法打开该平台的官网页面")
  static let webSnapshotFailed = Self(code: "web_snapshot_failed", message: "无法读取该平台的官网页面，请重新同步")
  static let musicUnavailable = Self(code: "unavailable", message: "此构建或系统环境无法使用 Apple Music 原生授权")
  static let musicUnauthorized = Self(code: "unauthorized", message: "请先授权 Apple Music")
  static let musicItemUnavailable = Self(code: "not_found", message: "Apple Music 中没有找到该项目")
  static let sodaClientMissing = Self(code: "not_found", message: "未找到汽水音乐客户端，请从汽水音乐官网下载安装")
  static let sodaClientUntrusted = Self(code: "soda_signature_invalid", message: "汽水音乐客户端签名验证失败，请从汽水音乐官网重新下载安装")
  static let sodaClientOpenFailed = Self(code: "soda_open_failed", message: "无法打开汽水音乐客户端，请尝试从访达打开")
}

enum SodaClient {
  private static let bundleID = "com.soda.music"
  private static let teamID = "3JTPEA4UU7"

  @MainActor
  static func open(
    arguments: Any?,
    locate: (String) -> URL?,
    isTrusted: (URL) -> Bool,
    launch: @MainActor (URL) async throws -> Void
  ) async throws {
    guard arguments == nil else { throw AccountFailure.invalidArguments }
    guard let appURL = locate(bundleID) else { throw AccountFailure.sodaClientMissing }
    guard isTrusted(appURL) else { throw AccountFailure.sodaClientUntrusted }
    do {
      try await launch(appURL)
    } catch {
      throw AccountFailure.sodaClientOpenFailed
    }
  }

  static func hasOfficialSignature(_ url: URL) -> Bool {
    // The Mac App Store uses Apple's leaf certificate. The developer's Team ID is in the signed code directory.
    let rule = """
      anchor apple generic and identifier "\(bundleID)" and (
        certificate leaf[field.1.2.840.113635.100.6.1.9] exists
        or (
          certificate 1[field.1.2.840.113635.100.6.2.6] exists
          and certificate leaf[field.1.2.840.113635.100.6.1.13] exists
          and certificate leaf[subject.OU] = "\(teamID)"
        )
      )
      """
    var requirement: SecRequirement?
    var code: SecStaticCode?
    let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate)
    guard SecRequirementCreateWithString(rule as CFString, SecCSFlags(), &requirement) == errSecSuccess,
          let requirement,
          SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(), &code) == errSecSuccess,
          let code,
          SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else { return false }

    var signingInformation: CFDictionary?
    let signingFlags = SecCSFlags(rawValue: kSecCSSigningInformation)
    guard SecCodeCopySigningInformation(code, signingFlags, &signingInformation) == errSecSuccess,
          let signingInformation else { return false }
    return (signingInformation as NSDictionary)[kSecCodeInfoTeamIdentifier as String] as? String == teamID
  }
}

struct AccountPage {
  let offset: Int
  let limit: Int

  init(_ arguments: [String: Any]) throws {
    guard let offset = Self.integer(arguments["offset"]), offset >= 0,
          let limit = Self.integer(arguments["limit"]), (1...100).contains(limit),
          offset <= Int(Int32.max) - limit else { throw AccountFailure.invalidArguments }
    self.offset = offset
    self.limit = limit
  }

  private static func integer(_ value: Any?) -> Int? {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
          !["f", "d"].contains(String(cString: number.objCType))
    else { return nil }
    return number as? Int
  }
}
