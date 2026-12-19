import Foundation
import Sparkle

/// Only an asset ID or a short-lived CDN URL crosses this boundary. The host has
/// already verified its release manifest. Sparkle separately authenticates the
/// raw archive against the public key embedded in the installed application.
struct UpdateRelease {
  let url: URL
  let requiresCredential: Bool
  let version: String
  let build: Int
  let length: Int
  let signature: String
  let format: String
  var filename: String { "XLMusic-\(version)-\(build).\(format)" }

  static func isKey(_ value: String?, bytes: Int) -> Bool {
    guard let value, value.utf8.count == (bytes + 2) / 3 * 4,
          let data = Data(base64Encoded: value), data.count == bytes,
          data.contains(where: { $0 != 0 }) else { return false }
    return data.base64EncodedString() == value
  }

  private static func integer(_ value: Any?) -> Int? {
    guard let number = value as? NSNumber,
          CFGetTypeID(number) != CFBooleanGetTypeID(),
          ["i", "q", "s"].contains(String(cString: number.objCType))
    else { return nil }
    return Int(exactly: number.int64Value)
  }

  static func asset(_ text: String) -> URL? {
    let hosts = ["release-assets.githubusercontent.com", "objects.githubusercontent.com"]
    guard text.utf8.count <= 8192,
          text.utf8.allSatisfy({ 33...126 ~= $0 && $0 != 92 }),
          let components = URLComponents(string: text),
          let host = components.host, hosts.contains(host),
          text.hasPrefix("https://\(host)/"),
          components.port == nil, components.user == nil, components.password == nil,
          components.fragment == nil, components.path.count > 1,
          let query = components.queryItems, !query.isEmpty,
          !query.contains(where: {
            ["token", "access_token", "authorization", "github_token"].contains($0.name.lowercased())
          }),
          let url = components.url, url.absoluteString == text
    else { return nil }
    return url
  }

  init?(_ arguments: Any?, currentBuild: Int) {
    guard let fields = arguments as? [String: Any], fields.count == 6,
          let version = fields["version"] as? String, version.utf8.count <= 32,
          let build = Self.integer(fields["build"]), currentBuild > 0, build > currentBuild,
          let length = Self.integer(fields["length"]), 1...2_147_483_648 ~= length,
          let signature = fields["signature"] as? String, Self.isKey(signature, bytes: 64),
          let format = fields["format"] as? String, ["dmg", "zip"].contains(format)
    else { return nil }
    let parts = version.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3, parts.allSatisfy({ part in
      guard let value = UInt32(part) else { return false }
      return String(value) == part
    }) else { return nil }
    if let text = fields["url"] as? String, let asset = Self.asset(text) {
      url = asset
      requiresCredential = false
    } else if let identifier = Self.integer(fields["assetId"]), identifier > 0,
              let api = URL(string: "https://api.github.com/repos/QingyChen/XLMusic/releases/assets/\(identifier)") {
      url = api
      requiresCredential = true
    } else { return nil }
    self.version = version
    self.build = build
    self.length = length
    self.signature = signature
    self.format = format
  }

  // Every interpolated field is either generated locally, numeric or canonical
  // base64. No release markdown, user text, remote URLs or credentials enter XML.
  func appcast(archive: URL) -> Data {
    Data("""
      <?xml version="1.0" encoding="utf-8"?>
      <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
        <channel>
          <title>XLMusic</title>
          <item>
            <title>XLMusic \(version)</title>
            <sparkle:version>\(build)</sparkle:version>
            <sparkle:shortVersionString>\(version)</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>12.0</sparkle:minimumSystemVersion>
            <enclosure url="\(archive.absoluteString)" length="\(length)"
              type="application/octet-stream" sparkle:edSignature="\(signature)" />
          </item>
        </channel>
      </rss>
      """.utf8)
  }

  func matches(_ item: SUAppcastItem, archive: URL?) -> Bool {
    guard let archive, item.fileURL?.absoluteURL == archive,
          item.versionString == String(build), item.displayVersionString == version,
          item.contentLength == UInt64(length), !item.isDeltaUpdate,
          item.installationType == "application", item.infoURL == nil, item.releaseNotesURL == nil,
          let enclosure = item.propertiesDictionary["enclosure"] as? [String: Any],
          enclosure["sparkle:edSignature"] as? String == signature else { return false }
    return true
  }
}

@MainActor
final class UpdateInstaller: NSObject, SPUUpdaterDelegate {
  enum Failure: String, Error { case unavailable, invalid, busy, start, credential }
  private let makeDriver: @MainActor () -> SPUUserDriver
  private let readCredential: () async throws -> String?
  private let finished: (Bool) -> Void
  private var readingCredential = false
  private var relay: UpdateRelay?
  private var updater: SPUUpdater?

  init(makeDriver: @escaping @MainActor () -> SPUUserDriver = {
    SPUStandardUserDriver(hostBundle: .main, delegate: nil)
  }, readCredential: @escaping () async throws -> String?,
     finished: @escaping (Bool) -> Void) {
    self.makeDriver = makeDriver
    self.readCredential = readCredential
    self.finished = finished
    super.init()
  }

  private var build: Int? {
    (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String).flatMap(Int.init)
  }

  var available: Bool {
    guard let build, build > 0 else { return false }
    return UpdateRelease.isKey(Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String, bytes: 32)
  }

  func install(_ arguments: Any?, completion: @escaping (Failure?) -> Void) {
    guard available, let build else { return completion(.unavailable) }
    guard !readingCredential, relay == nil, updater?.sessionInProgress != true else { return completion(.busy) }
    guard let release = UpdateRelease(arguments, currentBuild: build) else { return completion(.invalid) }
    guard release.requiresCredential else { return begin(release, token: nil, completion: completion) }
    readingCredential = true
    Task { @MainActor in
      let token = try? await readCredential()
      readingCredential = false
      guard let token, !token.isEmpty else { return completion(.credential) }
      begin(release, token: token, completion: completion)
    }
  }

  private func begin(_ release: UpdateRelease, token: String?, completion: @escaping (Failure?) -> Void) {
    do {
      let relay = try UpdateRelay(release, token: token)
      self.relay = relay
      relay.start { [weak self, weak relay] ready in
        guard let self, let relay, self.relay === relay else { return completion(.start) }
        do {
          guard ready else { throw Failure.start }
          let updater = self.updater ?? SPUUpdater(
            hostBundle: .main, applicationBundle: .main,
            userDriver: self.makeDriver(), delegate: self)
          if self.updater == nil {
            try updater.start()
            self.updater = updater
          }
          guard updater.canCheckForUpdates else { throw Failure.busy }
          updater.checkForUpdates()
          completion(nil)
        } catch {
          self.cleanup()
          completion(error as? Failure ?? .start)
        }
      }
    } catch {
      completion(.start)
    }
  }

  private func cleanup() {
    relay?.stop()
    relay = nil
  }

  func feedURLString(for updater: SPUUpdater) -> String? {
    relay?.feedURL?.absoluteString
  }

  func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
    guard updateCheck == .updates, relay?.feedURL != nil else { throw Failure.unavailable }
  }

  func updater(_ updater: SPUUpdater, shouldProceedWithUpdate item: SUAppcastItem,
               updateCheck: SPUUpdateCheck) throws {
    guard updateCheck == .updates, let relay, relay.release.matches(item, archive: relay.archiveURL)
    else { throw Failure.invalid }
  }

  func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
               error: Error?) {
    guard updateCheck == .updates, relay != nil else { return }
    cleanup()
    guard let error = error as NSError? else { return finished(false) }
    let cancelled = (error.domain == SUSparkleErrorDomain && error.code == Int(SUError.installationCanceledError.rawValue))
      || (error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled)
    finished(!cancelled)
  }
}
