import Darwin
import Foundation
import Security

@main
enum AccountAcceptance {
  private static let providers: [AccountProvider] = [.netease, .qq, .kugou, .spotify, .soda]
  private static let fixtures = Dictionary(uniqueKeysWithValues: providers.map {
    ($0, "synthetic-\($0.rawValue)-音乐")
  })
  private static let otherProviders = providers.filter { $0 != .soda }
  private static let otherFixtures = fixtures.filter { $0.key != .soda }
  private static let sandboxKeys = [
    "com.apple.security.app-sandbox",
    "com.apple.security.network.client",
    "com.apple.security.network.server",
  ]

  static func main() {
    // Bound the signed process even if a socket operation stalls.
    alarm(15)
    signal(SIGPIPE, SIG_IGN)
    defer { alarm(0) }
    do {
      try run()
    } catch let error as AccountFailure {
      stop(error.code)
    } catch {
      stop(error.localizedDescription)
    }
  }

  private static func run() throws {
    try checkRuntimeEntitlements()
    switch CommandLine.arguments.dropFirst().first {
    case "seed":
      try checkSandboxRead()
      let items = MemoryItems()
      let store = try open(items)
      try checkValues(in: store, expected: [:])
      for (provider, value) in fixtures {
        try store.write(value, for: provider)
      }
      try checkValues(in: store, expected: fixtures)
      try save(items, expected: fixtures)
      report("PASS signed SecTask lookup returned {} for application identifier and keychain access groups")
      report("PASS runtime app sandbox, network client and network server entitlements are enabled")
      report("PASS sandbox denied reading the host-owned fixture outside the test bundle")
      report("PASS isolated NetEase, QQ, Kugou, Spotify and Soda writes with kSecUseDataProtectionKeychain=false")
    case "reopen-disabled":
      let items = MemoryItems(try readSnapshot())
      let store = try open(items)
      // The caller implements disable by skipping credential access for Soda.
      try checkValues(in: store, expected: otherFixtures, checking: otherProviders)
      try save(items, expected: fixtures)
      report("PASS simulated disabled Soda left its fixture intact while the four active providers reopened")
    case "reopen":
      let items = MemoryItems(try readSnapshot())
      let store = try open(items)
      try checkValues(in: store, expected: fixtures)
      try checkFailures()

      var updated = fixtures
      updated[.soda] = "synthetic-soda-updated"
      try store.write("synthetic-soda-updated", for: .soda)
      try checkValues(in: store, expected: updated)
      try store.delete(.soda)
      try store.delete(.soda)
      try checkValues(in: store, expected: otherFixtures)
      try save(items, expected: otherFixtures)
      report("PASS fresh signed process recovered re-enabled Soda; updating and logging out of Soda left four other fixtures intact")
      report("PASS errSecAuthFailed and errSecInteractionNotAllowed both returned keychain_error with no store fallback")
    case "clear-remaining":
      let items = MemoryItems(try readSnapshot())
      let store = try open(items)
      try checkValues(in: store, expected: otherFixtures)
      report("PASS another signed process found Soda still cleared and recovered the four other providers")

      var remaining = otherFixtures
      try store.write("synthetic-spotify-updated", for: .spotify)
      remaining[.spotify] = "synthetic-spotify-updated"
      try checkValues(in: store, expected: remaining)
      for provider in otherProviders {
        try store.delete(provider)
        try store.delete(provider)
        remaining.removeValue(forKey: provider)
        try checkValues(in: store, expected: remaining)
      }
      try save(items, expected: [:])
      report("PASS Spotify updates and repeated logouts of the remaining providers stayed provider-scoped")
    case "verify-cleared":
      let items = MemoryItems(try readSnapshot())
      let store = try open(items)
      try checkValues(in: store, expected: [:])
      try require(items.snapshot().isEmpty, "Reopened snapshot still has items")
      report("PASS final signed process found all five providers cleared")
      try LoopbackCallback.run()
      report("PASS one-shot HTTP callback on an OS-assigned 127.0.0.1 port; the listener closed after accepting")
    default:
      throw AcceptanceFailure("Unknown test phase")
    }
  }

  private static func checkRuntimeEntitlements() throws {
    let accountEntitlements = try AccountKeychain.acceptanceEntitlements()
    try require(accountEntitlements.isEmpty,
                "Expected an empty ad hoc entitlement lookup, got keys: \(accountEntitlements.keys.sorted())")
    guard let task = SecTaskCreateFromSelf(nil),
          let values = SecTaskCopyValuesForEntitlements(task, sandboxKeys as CFArray, nil) as? [String: Any]
    else { throw AcceptanceFailure("Could not read the signed sandbox and network entitlements") }
    for key in sandboxKeys {
      try require(values[key] as? Bool == true, "Missing runtime entitlement: \(key)")
    }
  }

  private static func checkSandboxRead() throws {
    let fixture = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("sandbox-read-fixture.txt")
    let descriptor = Darwin.open(fixture.path, O_RDONLY)
    if descriptor >= 0 {
      close(descriptor)
      throw AcceptanceFailure("The signed process could open the fixture outside the test bundle")
    }
    let status = errno
    try require(status == EPERM || status == EACCES, "Expected a sandbox read denial, got errno \(status)")
  }

  private static func open(_ items: MemoryItems) throws -> AccountKeychain.Store {
    try AccountKeychain.Store(entitlements: AccountKeychain.acceptanceEntitlements, items: items)
  }

  private static func checkValues(
    in store: AccountKeychain.Store, expected: [AccountProvider: String], checking providersToCheck: [AccountProvider] = providers
  ) throws {
    for provider in providersToCheck {
      try require(try store.read(provider) == expected[provider], "Unexpected stored value for \(provider.rawValue)")
    }
  }

  private static func checkFailures() throws {
    let original = ["spotify": Data("synthetic-original".utf8)]
    // These model denied access and a locked store that would require interaction.
    for status in [errSecAuthFailed, errSecInteractionNotAllowed] {
      let blocked = MemoryItems(original, failures: [.read: status, .update: status, .delete: status])
      let store = try open(blocked)
      try expectKeychainError("read", status) { _ = try store.read(.spotify) }
      try expectKeychainError("update", status) { try store.write("synthetic-blocked", for: .spotify) }
      try expectKeychainError("delete", status) { try store.delete(.spotify) }
      try require(blocked.operations() == [.read, .update, .delete], "Unexpected operation after OSStatus \(status)")
      try require(blocked.snapshot() == original, "Denied operations changed the stored fixture")

      let blockedInsert = MemoryItems(failures: [.add: status])
      let emptyStore = try open(blockedInsert)
      try expectKeychainError("add", status) { try emptyStore.write("synthetic-blocked", for: .netease) }
      try require(blockedInsert.operations() == [.update, .add], "Unexpected operation after add returned OSStatus \(status)")
      try require(blockedInsert.snapshot().isEmpty, "Denied insert left a stored fixture")
    }
  }

  private static func expectKeychainError(_ operation: String, _ status: OSStatus, _ body: () throws -> Void) throws {
    do {
      try body()
      throw AcceptanceFailure("Expected \(operation) to return keychain_error for OSStatus \(status)")
    } catch let error as AccountFailure where error.code == "keychain_error" {}
  }

  private static func readSnapshot() throws -> [String: Data] {
    let data = try FileHandle.standardInput.readToEnd() ?? Data()
    return try JSONDecoder().decode([String: Data].self, from: data)
  }

  private static func save(_ items: MemoryItems, expected: [AccountProvider: String]) throws {
    let snapshot = items.snapshot()
    let expectedItems = Dictionary(uniqueKeysWithValues: expected.map { ($0.key.rawValue, Data($0.value.utf8)) })
    try require(snapshot == expectedItems, "Unexpected synthetic items in \(CommandLine.arguments[1])")
    let data = try JSONEncoder().encode(snapshot)
    try FileHandle.standardOutput.write(contentsOf: data)
  }

  private static func report(_ message: String) {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
  }

  fileprivate static func stop(_ message: String) -> Never {
    report("FAIL macOS account acceptance: \(message)")
    exit(EXIT_FAILURE)
  }
}

struct AcceptanceFailure: LocalizedError {
  let errorDescription: String?

  init(_ message: String) { errorDescription = message }
}

func require(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
  if try !condition() { throw AcceptanceFailure(message) }
}

private final class MemoryItems: AccountKeychain.ItemOperations, @unchecked Sendable {
  typealias Attributes = AccountKeychain.Attributes

  enum Operation: Hashable {
    case read, update, add, delete
  }

  private let lock = NSLock()
  private let failures: [Operation: OSStatus]
  private var records: [String: Data]
  private var calls: [Operation] = []

  init(_ records: [String: Data] = [:], failures: [Operation: OSStatus] = [:]) {
    self.records = records
    self.failures = failures
  }

  func copyMatching(_ query: Attributes) -> (OSStatus, CFTypeRef?) {
    perform(.read, query)
  }

  func update(_ query: Attributes, attributes: Attributes) -> OSStatus {
    guard attributes.count == 1 else { AccountAcceptance.stop("Unexpected keychain update attributes") }
    return perform(.update, query, value: attributes[kSecValueData as String] as? Data).0
  }

  func add(_ query: Attributes) -> OSStatus {
    perform(.add, query, value: query[kSecValueData as String] as? Data).0
  }

  func delete(_ query: Attributes) -> OSStatus {
    perform(.delete, query).0
  }

  func snapshot() -> [String: Data] { lock.withLock { records } }
  func operations() -> [Operation] { lock.withLock { calls } }

  private func perform(_ operation: Operation, _ query: Attributes, value: Data? = nil) -> (OSStatus, CFTypeRef?) {
    guard query[kSecUseDataProtectionKeychain as String] as? Bool == false,
          query[kSecAttrSynchronizable as String] == nil,
          query[kSecAttrAccessible as String] == nil,
          query[kSecAttrAccessGroup as String] == nil,
          query[kSecClass as String] as? String == kSecClassGenericPassword as String,
          query[kSecAttrService as String] as? String == "com.xinglanzhenke.xlmusic.accounts",
          let account = query[kSecAttrAccount as String] as? String,
          ["netease", "qq", "kugou", "spotify", "soda"].contains(account),
          (query[kSecReturnData as String] as? Bool) == (operation == .read ? true : nil),
          (query[kSecMatchLimit as String] as? String) == (operation == .read ? kSecMatchLimitOne as String : nil)
    else { AccountAcceptance.stop("Unexpected file-based keychain query for \(operation)") }

    return lock.withLock {
      calls.append(operation)
      if let status = failures[operation] { return (status, nil) }
      switch operation {
      case .read:
        guard let value = records[account] else { return (errSecItemNotFound, nil) }
        return (errSecSuccess, value as CFData)
      case .update:
        guard records[account] != nil else { return (errSecItemNotFound, nil) }
        guard let value else { return (errSecParam, nil) }
        records[account] = value
      case .add:
        guard records[account] == nil else { return (errSecDuplicateItem, nil) }
        guard let value else { return (errSecParam, nil) }
        records[account] = value
      case .delete:
        guard records.removeValue(forKey: account) != nil else { return (errSecItemNotFound, nil) }
      }
      return (errSecSuccess, nil)
    }
  }
}
