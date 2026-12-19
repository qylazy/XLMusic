import Foundation
import Security

@main
enum AccountKeychainTests {
  private typealias Attributes = AccountKeychain.Attributes

  private enum Operation: Equatable {
    case read, update, add, delete
  }

  private struct Call {
    let operation: Operation
    let query: Attributes
    let attributes: Attributes
  }

  private struct Reply {
    let status: OSStatus
    let item: CFTypeRef?

    init(_ status: OSStatus, _ item: CFTypeRef? = nil) {
      self.status = status
      self.item = item
    }
  }

  private final class ScriptedItems: AccountKeychain.ItemOperations, @unchecked Sendable {
    private let lock = NSLock()
    private let replies: [Reply]
    private var calls: [Call] = []

    init(_ replies: [Reply]) { self.replies = replies }

    func copyMatching(_ query: Attributes) -> (OSStatus, CFTypeRef?) {
      let reply = record(.read, query)
      return (reply.status, reply.item)
    }

    func update(_ query: Attributes, attributes: Attributes) -> OSStatus {
      record(.update, query, attributes).status
    }

    func add(_ item: Attributes) -> OSStatus { record(.add, item).status }
    func delete(_ query: Attributes) -> OSStatus { record(.delete, query).status }

    private func record(_ operation: Operation, _ query: Attributes, _ attributes: Attributes = [:]) -> Reply {
      lock.withLock {
        let index = calls.count
        calls.append(Call(operation: operation, query: query, attributes: attributes))
        return index < replies.count ? replies[index] : Reply(errSecInternalComponent)
      }
    }

    func recordedCalls() -> [Call] { lock.withLock { calls } }
  }

  private struct CheckFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
  }

  private static let appID = "com.apple.application-identifier"
  private static let groups = "keychain-access-groups"
  private static let teamID = "com.apple.developer.team-identifier"
  private static let secret = "fixture-密钥-🎵"

  static func main() throws {
    for provider in AccountProvider.allCases {
      try checkQuery(AccountKeychain.query(for: provider), provider: provider, usesDataProtection: true)
    }
    try expect(Set(AccountProvider.allCases.map(\.rawValue)).count == AccountProvider.allCases.count,
               "Each provider must use a distinct account attribute")

    let signed: Attributes = [appID: "TESTTEAM01.com.example.xlmusic"]
    let local: Attributes = ["com.apple.security.app-sandbox": true]
    try checkAIRegistration()
    try checkAIIsolation(signed, usesDataProtection: true)
    try checkAIIsolation(local, usesDataProtection: false)
    try checkOperations(entitlements: signed, usesDataProtection: true)
    try checkOperations(entitlements: local, usesDataProtection: false)
    try checkSelection([groups: ["TESTTEAM01.com.example.xlmusic"]], usesDataProtection: true)
    try checkSelection([teamID: "TESTTEAM01", groups: [String]()], usesDataProtection: false)
    try checkSelection([:], usesDataProtection: false)

    let unused = ScriptedItems([])
    try expectKeychainError { _ = try AccountKeychain.Store(entitlements: { [appID: true] }, items: unused) }
    try expectKeychainError { _ = try AccountKeychain.Store(entitlements: { [groups: [""]] }, items: unused) }
    do {
      _ = try AccountKeychain.Store(entitlements: { throw CheckFailure("Entitlements unavailable") }, items: unused)
      throw CheckFailure("Entitlement lookup should have failed")
    } catch let error as CheckFailure where error.errorDescription == "Entitlements unavailable" {}
    try expect(unused.recordedCalls().isEmpty, "Failed selection must not call SecItem")

    for (values, usesDataProtection) in [(signed, true), (local, false)] {
      try checkErrors(entitlements: values, usesDataProtection: usesDataProtection)
    }
    print("PASS: keychain selection, provider isolation, item attributes, updates, deletes and errors")
  }

  private static func checkAIIsolation(_ entitlements: Attributes, usesDataProtection: Bool) throws {
    let items = ScriptedItems([])
    let store = try AccountKeychain.Store(entitlements: { entitlements }, items: items)
    let expected = Set(["chatgpt", "openai", "anthropic", "gemini", "deepseek", "qwen", "moonshot",
                        "zhipu", "doubao", "openrouter", "ollama", "custom"])
    try expect(Set(AiService.allCases.map(\.rawValue)) == expected, "Keep the AI allowlist aligned with Flutter")
    for service in AiService.allCases {
      let query = store.aiQuery(service)
      try expect(query[kSecAttrAccount as String] as? String == service.rawValue, "AI providers must be isolated")
      try expect(query[kSecAttrService as String] as? String == "com.xinglanzhenke.xlmusic.ai", "No music credentials")
      try expect(query[kSecUseDataProtectionKeychain as String] as? Bool == usesDataProtection, "Keychain selection")
      try expect(query[kSecAttrSynchronizable as String] as? Bool != true, "No sync of AI tokens")
    }
    try expect(items.recordedCalls().isEmpty, "Creating a query is passive")
  }

  private static func checkAIRegistration() throws {
    let host = "https://auth.openai.com"
    let callback = "http%3A%2F%2F127.0.0.1%3A12345%2Fauth%2Fcallback"
    let request = host + "/api/accounts/authorize?response_type=code&client_id=dynamic_agent_client" +
      "&agent_name_hint=XLMusic&ext_agent_host_id=urn%3Auuid%3A13f28b80-2f95-424b-a09c-2464a9c1b4f3" +
      "&scope=openid+profile+email+offline_access+resource.invoke+chatgpt.tokens.use.direct" +
      "&nonce=nonce&state=state&code_challenge_method=S256&code_challenge=challenge" +
      "&resource=https%3A%2F%2Fapi.openai.com%2Fv1&redirect_uri=" + callback
    let usage = "https://chatgpt.com/settings/usage"
    try expect(AiService.permittedURL(request) != nil, "Explicit sign-in with loopback callback")
    try expect(AiService.permittedURL(usage) != nil, "ChatGPT account usage")
    for invalid in [
      request + "&redirect_uri=" + callback, request + "#redirect", request + "&next=https://example.com",
      request.replacingOccurrences(of: "127.0.0.1", with: "localhost"),
      request.replacingOccurrences(of: "12345", with: "0"),
      request.replacingOccurrences(of: "auth.openai.com", with: "auth.openai.com.example.com"),
      request.replacingOccurrences(of: "S256", with: "plain"),
      request.replacingOccurrences(of: "resource.invoke", with: "another_scope"),
      request.replacingOccurrences(of: "api.openai.com", with: "example.com"),
      usage + "?other=1", "https://chatgpt.com/",
    ] {
      try expect(AiService.permittedURL(invalid) == nil, "Reject foreign or malformed AI navigation")
    }
  }

  private static func checkSelection(_ entitlements: Attributes, usesDataProtection: Bool) throws {
    let items = ScriptedItems([Reply(errSecItemNotFound)])
    let store = try AccountKeychain.Store(entitlements: { entitlements }, items: items)
    let result = try store.read(.spotify)
    try expect(result == nil, "A missing item should read as nil")
    try checkCalls(items, operations: [.read], providers: [.spotify], usesDataProtection: usesDataProtection)
  }

  private static func checkOperations(entitlements: Attributes, usesDataProtection: Bool) throws {
    let items = ScriptedItems([
      Reply(errSecItemNotFound), Reply(errSecItemNotFound), Reply(errSecSuccess),
      Reply(errSecSuccess, Data(secret.utf8) as CFData), Reply(errSecSuccess),
      Reply(errSecItemNotFound), Reply(errSecDuplicateItem), Reply(errSecSuccess),
      Reply(errSecSuccess), Reply(errSecItemNotFound),
    ])
    let store = try AccountKeychain.Store(entitlements: { entitlements }, items: items)
    let missing = try store.read(.apple)
    try expect(missing == nil, "Apple uses its own entry")
    try store.write(secret, for: .spotify)
    let token = try store.read(.spotify)
    try expect(token == secret, "Reads should decode the UTF-8 token")
    try store.write(secret, for: .spotify)
    try store.write(secret, for: .spotify)
    try store.delete(.apple)
    try store.delete(.spotify)

    try checkCalls(items,
                   operations: [.read, .update, .add, .read, .update, .update, .add, .update, .delete, .delete],
                   providers: [.apple, .spotify, .spotify, .spotify, .spotify, .spotify, .spotify, .spotify, .apple, .spotify],
                   usesDataProtection: usesDataProtection)
  }

  private static func checkErrors(entitlements: Attributes, usesDataProtection: Bool) throws {
    for status in [errSecMissingEntitlement, errSecAuthFailed, errSecInteractionNotAllowed, errSecUserCanceled] {
      let items = ScriptedItems(Array(repeating: Reply(status), count: 3))
      let store = try AccountKeychain.Store(entitlements: { entitlements }, items: items)
      try expectKeychainError { _ = try store.read(.spotify) }
      try expectKeychainError { try store.write(secret, for: .spotify) }
      try expectKeychainError { try store.delete(.spotify) }
      try checkCalls(items, operations: [.read, .update, .delete], providers: Array(repeating: .spotify, count: 3),
                     usesDataProtection: usesDataProtection)
    }

    let failures = ScriptedItems([
      Reply(errSecSuccess, "not data" as CFString), Reply(errSecSuccess, Data([0xff]) as CFData),
      Reply(errSecItemNotFound), Reply(errSecAuthFailed),
      Reply(errSecItemNotFound), Reply(errSecDuplicateItem), Reply(errSecInteractionNotAllowed),
    ])
    let store = try AccountKeychain.Store(entitlements: { entitlements }, items: failures)
    try expectKeychainError { _ = try store.read(.spotify) }
    try expectKeychainError { _ = try store.read(.spotify) }
    try expectKeychainError { try store.write(secret, for: .spotify) }
    try expectKeychainError { try store.write(secret, for: .spotify) }
    try checkCalls(failures, operations: [.read, .read, .update, .add, .update, .add, .update],
                   providers: Array(repeating: .spotify, count: 7), usesDataProtection: usesDataProtection)
  }

  private static func checkCalls(
    _ items: ScriptedItems, operations: [Operation], providers: [AccountProvider], usesDataProtection: Bool
  ) throws {
    let calls = items.recordedCalls()
    try expect(calls.map(\.operation) == operations, "Unexpected SecItem operation sequence")
    for (call, provider) in zip(calls, providers) {
      try checkQuery(call.query, provider: provider, usesDataProtection: usesDataProtection)
      if call.operation == .read {
        try expect(call.query[kSecReturnData as String] as? Bool == true, "Read must request the token data")
        try expect(call.query[kSecMatchLimit as String] as? String == kSecMatchLimitOne as String,
                   "Read must request one item")
      } else {
        try expect(call.query[kSecReturnData as String] == nil && call.query[kSecMatchLimit as String] == nil,
                   "Mutations must not use read result options")
      }
      if call.operation == .add {
        try expect(call.query[kSecValueData as String] as? Data == Data(secret.utf8), "Add must write UTF-8 data")
        let accessible = call.query[kSecAttrAccessible as String] as? String
        try expect(accessible == (usesDataProtection ? kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String : nil),
                   "Only Data Protection inserts should set the accessibility class")
      } else {
        try expect(call.query[kSecAttrAccessible as String] == nil && call.query[kSecValueData as String] == nil,
                   "Search criteria must omit the payload and accessibility class")
      }
      if call.operation == .update {
        try expect(call.attributes.count == 1 && call.attributes[kSecValueData as String] as? Data == Data(secret.utf8),
                   "Update must modify only the stored value")
      }
    }
  }

  private static func checkQuery(_ query: Attributes, provider: AccountProvider, usesDataProtection: Bool) throws {
    try expect(query[kSecClass as String] as? String == kSecClassGenericPassword as String,
               "Account secrets must be generic passwords")
    try expect(query[kSecAttrService as String] as? String == "com.xinglanzhenke.xlmusic.accounts",
               "Entries must use the account service namespace")
    try expect(query[kSecAttrAccount as String] as? String == provider.rawValue, "Wrong provider account key")
    try expect(query[kSecUseDataProtectionKeychain as String] as? Bool == usesDataProtection,
               "Every operation must explicitly select the configured keychain")
    let synchronizable = query[kSecAttrSynchronizable as String] as? Bool
    try expect(synchronizable == (usesDataProtection ? false : nil), "Account items must stay on this Mac")
  }

  private static func expectKeychainError(_ operation: () throws -> Void) throws {
    do {
      try operation()
      throw CheckFailure("Expected a keychain failure")
    } catch let error as AccountFailure where error.code == "keychain_error" {}
  }

  private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw CheckFailure(message) }
  }
}
