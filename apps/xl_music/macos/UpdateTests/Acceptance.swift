// Standalone, background-only Sparkle smoke test. No NSApplication, real API
// requests, accounts, installer launch or changes to the installed player.
import Foundation
import LocalAuthentication
import Security
import Sparkle

private let fixture: [String: Any] = [
  "url": "https://release-assets.githubusercontent.com/12/34?sig=PRIVATE_TICKET",
  "version": "1.2.3", "build": 2, "length": 2 * 1024 * 1024,
  "signature": Data(repeating: 17, count: 64).base64EncodedString(), "format": "dmg",
]

private func check(_ ok: Bool, _ stage: String = #function) {
  guard ok else { print("Update test failed: \(stage)"); exit(1) }
}

private func github(_ id: Any) -> [String: Any] {
  var fields = fixture
  fields["url"] = nil
  fields["assetId"] = id
  return fields
}

private let secret = "github_pat_" + String(repeating: "A", count: 24)

private final class MemoryItems: AccountKeychain.ItemOperations, @unchecked Sendable {
  typealias Fields = AccountKeychain.Attributes
  var data: Data?
  var locked = false
  var silenced = false
  let protected: Bool
  init(protected: Bool) { self.protected = protected }

  private func validate(_ query: Fields) {
    check(query[kSecAttrService as String] as? String == "com.xinglanzhenke.xlmusic.updates")
    check(query[kSecAttrAccount as String] as? String == "QingyChen/XLMusic")
    check(query[kSecUseDataProtectionKeychain as String] as? Bool == protected)
    if protected {
      check(query[kSecAttrSynchronizable as String] as? Bool == false)
      check((query[kSecUseAuthenticationContext as String] as? LAContext)?.interactionNotAllowed == true)
    } else { check(silenced) }
  }

  func withoutInteraction<T>(_ operation: () throws -> T) throws -> T {
    check(!silenced)
    silenced = true
    defer { silenced = false }
    return try operation()
  }

  func copyMatching(_ query: Fields) -> (OSStatus, CFTypeRef?) {
    validate(query)
    if locked { return (errSecInteractionNotAllowed, nil) }
    guard let data else { return (errSecItemNotFound, nil) }
    return (errSecSuccess, data as NSData)
  }

  func update(_ query: Fields, attributes: Fields) -> OSStatus {
    validate(query)
    guard data != nil else { return errSecItemNotFound }
    data = attributes[kSecValueData as String] as? Data
    return errSecSuccess
  }

  func add(_ item: Fields) -> OSStatus {
    validate(item)
    if protected {
      check(item[kSecAttrAccessible as String] as? String == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
    }
    data = item[kSecValueData as String] as? Data
    return errSecSuccess
  }

  func delete(_ query: Fields) -> OSStatus {
    validate(query)
    guard data != nil else { return errSecItemNotFound }
    data = nil
    return errSecSuccess
  }
}

// The only user action allowed by this driver is to dismiss the update.
@MainActor
private final class Probe: NSObject, SPUUserDriver {
  var started = false
  var found = false
  var dismissed = false

  func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) { started = true }
  func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState,
                       reply: @escaping (SPUUserUpdateChoice) -> Void) {
    check(started && item.versionString == "2" && item.displayVersionString == "1.2.3")
    check(item.fileURL?.host == "127.0.0.1" && item.fileURL?.pathExtension == "dmg")
    check(item.contentLength == 2 * 1024 * 1024)
    let release = UpdateRelease(fixture, currentBuild: 1)!
    check(release.matches(item, archive: item.fileURL))
    check(!release.matches(item, archive: release.url))
    var altered = fixture
    altered["signature"] = Data(repeating: 18, count: 64).base64EncodedString()
    check(!UpdateRelease(altered, currentBuild: 1)!.matches(item, archive: item.fileURL))
    found = true
    reply(.dismiss)
  }
  func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
    check(false, "no update: \((error as NSError).code)")
  }
  func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
    check(false, "updater error: \((error as NSError).code)")
  }
  func dismissUpdateInstallation() {
    check(found)
    dismissed = true
  }
  func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) { check(false) }
  func showUpdateReleaseNotes(with downloadData: SPUDownloadData) { check(false) }
  func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) { check(false) }
  func showDownloadInitiated(cancellation: @escaping () -> Void) { cancellation(); check(false) }
  func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) { check(false) }
  func showDownloadDidReceiveData(ofLength length: UInt64) { check(false) }
  func showDownloadDidStartExtractingUpdate() { check(false) }
  func showExtractionReceivedProgress(_ progress: Double) { check(false) }
  func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) { check(false) }
  func showInstallingUpdate(withApplicationTerminated terminated: Bool,
                            retryTerminatingApplication: @escaping () -> Void) { check(false) }
  func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { check(false) }
}

private final class Stub: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    let url = request.url!
    check(request.value(forHTTPHeaderField: "Cookie") == nil)
    if url.host == "api.github.com" {
      check(url.absoluteString == "https://api.github.com/repos/QingyChen/XLMusic/releases/assets/\(url.lastPathComponent)")
      check(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(secret)")
      check(request.value(forHTTPHeaderField: "Accept") == "application/octet-stream")
      check(request.value(forHTTPHeaderField: "X-GitHub-Api-Version") == "2026-03-10")
      if url.lastPathComponent != "1" {
        let status = url.lastPathComponent == "4" ? 301 : 302
        let target = url.lastPathComponent == "3" ? "https://example.com/bad?sig=T" : fixture["url"] as! String
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Location": target])!
        var proposed = request
        proposed.url = URL(string: target)!
        client?.urlProtocol(self, wasRedirectedTo: proposed, redirectResponse: response)
        return
      }
    } else {
      check(url.absoluteString.hasPrefix(fixture["url"] as! String))
      check(request.value(forHTTPHeaderField: "Authorization") == nil)
      check(request.value(forHTTPHeaderField: "X-GitHub-Api-Version") == nil)
      check(!String(describing: request.allHTTPHeaderFields).contains(secret))
      if url.absoluteString.hasSuffix("&redirect") {
        let target = fixture["url"] as! String
        let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1",
                                       headerFields: ["Location": target])!
        client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: target)!), redirectResponse: response)
        return
      }
    }
    let denied = url.absoluteString.hasSuffix("&denied")
    let short = url.absoluteString.hasSuffix("&short")
    let encoded = url.absoluteString.hasSuffix("&encoded")
    let metadata = url.absoluteString.hasSuffix("&metadata")
    let chunked = url.absoluteString.hasSuffix("&chunked")
    var fields = [
      "Content-Length": short ? "100" : "2097152",
      "Content-Encoding": encoded ? "gzip" : "identity",
      "Content-Type": metadata ? "application/json" : "application/octet-stream",
    ]
    if chunked { fields["Content-Length"] = nil }
    let response = HTTPURLResponse(url: url, statusCode: denied ? 403 : 200, httpVersion: "HTTP/1.1",
                                   headerFields: fields)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    if !denied && !short && !encoded {
      for i in 0..<32 {
        client?.urlProtocol(self, didLoad: Data(repeating: UInt8(i), count: 65536))
      }
    }
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}

@main @MainActor
private struct Acceptance {
  static func validate() {
    check(UpdateRelease(fixture, currentBuild: 1) != nil)
    check(UpdateRelease(fixture, currentBuild: 2) == nil)
    check(UpdateRelease(fixture, currentBuild: 3) == nil)
    check(UpdateRelease(github(42), currentBuild: 1)?.requiresCredential == true)
    for value in [0, -1, true, "1", 1.5, NSNull()] as [Any] { check(UpdateRelease(github(value), currentBuild: 1) == nil) }
    var both = fixture
    both["assetId"] = 42
    check(UpdateRelease(both, currentBuild: 1) == nil)
    for (key, invalid) in [
      "build": [true, 2.0, "2", 0], "length": [0, -1, true, 2.5, 2_147_483_649],
      "version": ["1.1.1</item>", "1.2", "1.2.3 ", "1.02.3"],
      "signature": ["", Data(repeating: 1, count: 63).base64EncodedString()],
      "extra": ["PRIVATE"], "format": ["pkg", "zip?token=x"],
      "url": [
        "https://github.com/repos/release?sig=test", "https://release-assets.githubusercontent.com/foo",
        "https://objects.githubusercontent.com.evil.org/foo?sig=1",
        "http://objects.githubusercontent.com/foo?sig=1",
        "https://x@objects.githubusercontent.com/foo?sig=1",
        "https://objects.githubusercontent.com:8443/foo?sig=1",
        "https://objects.githubusercontent.com/foo?token=private",
        "https://objects.githubusercontent.com/foo?sig=1#fragment",
      ],
    ] as [String: [Any]] {
      for value in invalid {
        var fields = fixture
        fields[key] = value
        check(UpdateRelease(fields, currentBuild: 1) == nil, "invalid \(key)")
      }
    }
  }

  static func credentials() throws {
    for protected in [false, true] {
      let items = MemoryItems(protected: protected)
      let store = try AccountKeychain.Store(
        entitlements: { protected ? ["com.apple.application-identifier": "fixture"] : [:] }, items: items)
      check(try store.readUpdateCredential() == nil)
      try store.writeUpdateCredential(secret)
      check(try store.readUpdateCredential() == secret)
      for bad in ["", "a\r\nX-Test: injected", "fake abc", "ghp_" + String(repeating: "A", count: 36),
                  String(secret.dropLast()), secret + "-", secret + String(repeating: "A", count: 197)] {
        do { try store.writeUpdateCredential(bad); check(false, "bad credential") }
        catch { check(!String(describing: error).contains(secret)) }
      }
      let changed = secret + String(repeating: "Z", count: 196)
      try store.writeUpdateCredential(changed)
      check(try store.readUpdateCredential() == changed)
      items.locked = true
      do { _ = try store.readUpdateCredential(); check(false, "lock") }
      catch { check(!String(describing: error).contains(changed)) }
      items.locked = false
      items.data = Data()
      check(try store.readUpdateCredential() == nil)
      try store.deleteUpdateCredential()
      try store.deleteUpdateCredential()
      check(try store.readUpdateCredential() == nil)
    }
  }

  static func stream(_ test: String, assetID: Int? = nil) async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [Stub.self]
    var args = fixture
    args["url"] = (fixture["url"] as! String) + test
    let item = UpdateRelease(assetID.map(github) ?? args, currentBuild: 1)!
    let relay = try UpdateRelay(item, token: assetID == nil ? nil : secret, configuration: configuration)
    defer { relay.stop() }
    let ready = await withCheckedContinuation { continuation in
      relay.start { continuation.resume(returning: $0) }
    }
    check(ready)
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    let (feed, _) = try await session.data(from: relay.feedURL!)
    let xml = String(decoding: feed, as: UTF8.self)
    check(xml.contains("127.0.0.1") && !xml.contains("PRIVATE") && !xml.contains("github"))
    if (!test.isEmpty && test != "&chunked") || (assetID ?? 0) > 2 {
      do {
        _ = try await session.data(from: relay.archiveURL!)
        check(false, "invalid CDN response \(test)")
      } catch {
        check(!String(describing: error).contains("PRIVATE"))
      }
      return
    }
    let (archive, _) = try await session.data(from: relay.archiveURL!)
    check(archive.count == item.length)
    for i in 0..<32 { check(archive[i * 65536] == UInt8(i)) }
  }

  static func main() async {
    DispatchQueue.main.asyncAfter(deadline: .now() + 20) { check(false, "timeout") }
    validate()
    do {
      try credentials()
      for test in ["", "&denied", "&short", "&encoded", "&redirect", "&metadata", "&chunked"] {
        try await stream(test)
      }
      for id in 1...4 { try await stream("", assetID: id) }
    } catch {
      check(false, "stream: \((error as NSError).code)")
    }
    let driver = Probe()
    var reads = 0
    var finished = 0
    var endCycle: (() -> Void)?
    let installer = UpdateInstaller(makeDriver: { driver }, readCredential: {
      reads += 1
      return reads == 1 ? nil : secret
    }) { failed in
      check(!failed, "cycle failed")
      finished += 1
      guard let resume = endCycle else { return check(false, "duplicate finished event") }
      endCycle = nil
      DispatchQueue.main.async { resume() }
    }
    check(installer.available)
    installer.install(["unknown": "value"]) { check($0 == .invalid) }
    await withCheckedContinuation { continuation in
      installer.install(github(1)) { check($0 == .credential); continuation.resume() }
      installer.install(fixture) { check($0 == .busy) }
    }
    for attempt in 0..<2 {
      driver.started = false
      driver.found = false
      driver.dismissed = false
      await withCheckedContinuation { continuation in
        endCycle = { continuation.resume() }
        installer.install(attempt == 0 ? fixture : github(1)) { check($0 == nil, "start") }
        installer.install(fixture) { check($0 == .busy) }
      }
      check(driver.found && driver.dismissed)
      check(finished == attempt + 1 && reads == attempt + 1)
    }
    print("Signed-release metadata, loopback stream and Sparkle user check passed. Install dismissed.")
  }
}
