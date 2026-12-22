import Foundation
import LocalAuthentication
import Security

/// Independent namespace from platform accounts. Names also bound what the
/// Flutter bridge can address and can never be arbitrary service strings.
enum AiService: String, CaseIterable, Sendable {
  case chatgpt, openai, anthropic, gemini, deepseek, qwen, moonshot, zhipu, doubao
  case openrouter, ollama, custom

  static func permittedURL(_ raw: String) -> URL? {
    if raw == "https://chatgpt.com/settings/usage" { return URL(string: raw) }
    guard raw.utf8.count <= 16384,
          raw.hasPrefix("https://auth.openai.com/api/accounts/authorize?"),
          let parts = URLComponents(string: raw),
          parts.percentEncodedPath == "/api/accounts/authorize", parts.host == "auth.openai.com",
          parts.fragment == nil, let query = parts.queryItems,
          query.allSatisfy({ !$0.name.isEmpty && $0.value != nil }),
          Set(query.map(\.name)).count == query.count else { return nil }
    let params = Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value ?? "") })
    let allowed: Set<String> = [
      "response_type", "client_id", "agent_name_hint", "id_token_hint", "ext_agent_host_id",
      "redirect_uri", "scope", "resource", "state", "nonce", "code_challenge_method", "code_challenge"
    ]
    let scopes = Set((params["scope"] ?? "").replacingOccurrences(of: "+", with: " ").split(separator: " ").map(String.init))
    let host = params["ext_agent_host_id"] ?? ""
    guard Set(params.keys).isSubset(of: allowed),
          scopes == ["openid", "profile", "email", "offline_access", "resource.invoke", "chatgpt.tokens.use.direct"],
          let client = params["client_id"], !client.isEmpty, client.utf8.count <= 256,
          host.hasPrefix("urn:uuid:"), UUID(uuidString: String(host.dropFirst(9))) != nil,
          params["response_type"] == "code", params["code_challenge_method"] == "S256",
          params["code_challenge"]?.isEmpty == false, params["nonce"]?.isEmpty == false,
          params["state"]?.isEmpty == false, params["resource"] == "https://api.openai.com/v1",
          let redirect = params["redirect_uri"], let callback = URLComponents(string: redirect),
          let port = callback.port, (1...65535).contains(port),
          redirect == "http://127.0.0.1:\(port)/auth/callback" else { return nil }
    return parts.url
  }
}

enum AccountKeychain {
  typealias Attributes = [String: Any]

  private static let applicationIdentifier = "com.apple.application-identifier"
  private static let accessGroups = "keychain-access-groups"
  private static let queue = DispatchQueue(label: "com.xinglanzhenke.xlmusic.accounts.keychain")
  private static let systemStore = Result {
    try Store(entitlements: currentEntitlements, items: SystemItems())
  }

  static func query(for provider: AccountProvider) -> Attributes {
    query(for: provider, usesDataProtection: true)
  }

  private static func query(for provider: AccountProvider, usesDataProtection: Bool) -> Attributes {
    query(service: "com.xinglanzhenke.xlmusic.accounts", name: provider.rawValue, usesDataProtection: usesDataProtection)
  }

  private static func query(service: String, name: String, usesDataProtection: Bool) -> Attributes {
    var query: Attributes = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: name,
      // Explicit false keeps the macOS SecItem shim from searching both implementations.
      kSecUseDataProtectionKeychain as String: usesDataProtection,
    ]
    if usesDataProtection {
      query[kSecAttrSynchronizable as String] = false
    }
    return query
  }

  static func read(_ provider: AccountProvider) async throws -> String? {
    try await perform { try systemStore.get().read(provider) }
  }

  static func write(_ value: String, for provider: AccountProvider) async throws {
    try await perform { try systemStore.get().write(value, for: provider) }
  }

  static func delete(_ provider: AccountProvider) async throws {
    try await perform { try systemStore.get().delete(provider) }
  }

  static func readAI(_ service: AiService) async throws -> String? {
    try await perform {
      let store = try systemStore.get()
      return try store.read(store.aiQuery(service))
    }
  }

  static func writeAI(_ value: String, service: AiService) async throws {
    guard !value.isEmpty, value.utf8.count <= 262144 else { throw AccountFailure.invalidArguments }
    try await perform {
      let store = try systemStore.get()
      try store.write(value, query: store.aiQuery(service))
    }
  }

  static func deleteAI(_ service: AiService) async throws {
    try await perform {
      let store = try systemStore.get()
      try store.delete(store.aiQuery(service))
    }
  }

  static func readUpdateCredential() async throws -> String? {
    try await perform { try systemStore.get().readUpdateCredential() }
  }

  static func writeUpdateCredential(_ value: String) async throws {
    try await perform { try systemStore.get().writeUpdateCredential(value) }
  }

  static func deleteUpdateCredential() async throws {
    try await perform { try systemStore.get().deleteUpdateCredential() }
  }

  static func validUpdateCredential(_ token: String) -> Bool {
    // Match GitHubReleaseFeed.validToken. Classic PATs and OAuth credentials
    // must not enter the app's private-release credential slot.
    let prefix = "github_pat_"
    return token.hasPrefix(prefix) && (24...220).contains(token.utf8.count - prefix.utf8.count)
      && token.utf8.allSatisfy {
      (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 95
    }
  }

  private static func currentEntitlements() throws -> Attributes {
    let names = [applicationIdentifier, accessGroups]
    guard let task = SecTaskCreateFromSelf(nil),
          let entitlements = SecTaskCopyValuesForEntitlements(task, names as CFArray, nil) as? Attributes
    else { throw failure }
    return entitlements
  }

  protocol ItemOperations: Sendable {
    func copyMatching(_ query: Attributes) -> (OSStatus, CFTypeRef?)
    func update(_ query: Attributes, attributes: Attributes) -> OSStatus
    func add(_ item: Attributes) -> OSStatus
    func delete(_ query: Attributes) -> OSStatus
    func withoutInteraction<T>(_ operation: () throws -> T) throws -> T
  }

  private struct SystemItems: ItemOperations {
    // Ad-hoc builds have no private access group. The legacy macOS keychain
    // has no per-query LAContext equivalent. Scope this policy to one operation
    // on the same serial queue as the other keychain clients and restore it.
    @available(macOS, deprecated: 10.10)
    func withoutInteraction<T>(_ operation: () throws -> T) throws -> T {
      var allowed = DarwinBoolean(false)
      guard SecKeychainGetUserInteractionAllowed(&allowed) == errSecSuccess,
            SecKeychainSetUserInteractionAllowed(false) == errSecSuccess
      else { throw failure }
      defer { SecKeychainSetUserInteractionAllowed(allowed.boolValue) }
      return try operation()
    }

    func copyMatching(_ query: Attributes) -> (OSStatus, CFTypeRef?) {
      var item: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &item)
      return (status, item)
    }

    func update(_ query: Attributes, attributes: Attributes) -> OSStatus {
      SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    }

    func add(_ item: Attributes) -> OSStatus {
      SecItemAdd(item as CFDictionary, nil)
    }

    func delete(_ query: Attributes) -> OSStatus {
      SecItemDelete(query as CFDictionary)
    }
  }

  struct Store: Sendable {
    private let usesDataProtection: Bool
    private let items: any ItemOperations

    init(entitlements: () throws -> Attributes, items: any ItemOperations) throws {
      let values = try entitlements()
      // An App ID grants a private group even without the Keychain Sharing capability.
      // SecItem enforces access at runtime. The selected implementation stays fixed on errors.
      let appID = values[applicationIdentifier]
      let groups = values[accessGroups]
      guard appID == nil || (appID as? String)?.isEmpty == false,
            let keychainGroups = (groups ?? [String]()) as? [String],
            keychainGroups.allSatisfy({ !$0.isEmpty })
      else { throw failure }
      usesDataProtection = appID != nil || !keychainGroups.isEmpty
      self.items = items
    }

    func aiQuery(_ service: AiService) -> Attributes {
      AccountKeychain.query(service: "com.xinglanzhenke.xlmusic.ai", name: service.rawValue, usesDataProtection: usesDataProtection)
    }

    private func withUpdateItem<T>(_ operation: (Attributes) throws -> T) throws -> T {
      var query = AccountKeychain.query(service: "com.xinglanzhenke.xlmusic.updates",
                                         // Stable Keychain identifier from before the GitHub rename.
                                         name: "QingyChen/XLMusic", usesDataProtection: usesDataProtection)
      if usesDataProtection {
        let context = LAContext()
        context.interactionNotAllowed = true
        query[kSecUseAuthenticationContext as String] = context
      } else {
        return try items.withoutInteraction { try operation(query) }
      }
      return try operation(query)
    }

    func readUpdateCredential() throws -> String? {
      guard let value = try withUpdateItem({ try read($0) }), !value.isEmpty else { return nil }
      guard AccountKeychain.validUpdateCredential(value) else { throw failure }
      return value
    }

    func writeUpdateCredential(_ value: String) throws {
      guard AccountKeychain.validUpdateCredential(value) else { throw AccountFailure.invalidArguments }
      try withUpdateItem { try write(value, query: $0) }
    }

    func deleteUpdateCredential() throws {
      try withUpdateItem { try delete($0) }
    }

    func read(_ provider: AccountProvider) throws -> String? {
      try read(AccountKeychain.query(for: provider, usesDataProtection: usesDataProtection))
    }

    fileprivate func read(_ input: Attributes) throws -> String? {
      var query = input
      query[kSecReturnData as String] = true
      query[kSecMatchLimit as String] = kSecMatchLimitOne
      let (status, item) = items.copyMatching(query)
      if status == errSecItemNotFound { return nil }
      guard status == errSecSuccess, let data = item as? Data,
            let value = String(data: data, encoding: .utf8) else { throw failure }
      return value
    }

    func write(_ value: String, for provider: AccountProvider) throws {
      try write(value, query: AccountKeychain.query(for: provider, usesDataProtection: usesDataProtection))
    }

    fileprivate func write(_ value: String, query: Attributes) throws {
      let data = Data(value.utf8)
      let attributes: Attributes = [kSecValueData as String: data]
      var status = items.update(query, attributes: attributes)
      if status == errSecItemNotFound {
        var item = query
        item[kSecValueData as String] = data
        if usesDataProtection {
          item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        }
        status = items.add(item)
        if status == errSecDuplicateItem {
          status = items.update(query, attributes: attributes)
        }
      }
      guard status == errSecSuccess else { throw failure }
    }

    func delete(_ provider: AccountProvider) throws {
      try delete(AccountKeychain.query(for: provider, usesDataProtection: usesDataProtection))
    }

    fileprivate func delete(_ query: Attributes) throws {
      let status = items.delete(query)
      guard status == errSecSuccess || status == errSecItemNotFound else { throw failure }
    }
  }

  private static let failure = AccountFailure(code: "keychain_error", message: "无法访问此应用的本机钥匙串")

  private static func perform<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
      queue.async {
        continuation.resume(with: Result(catching: operation))
      }
    }
  }
}

// Alternate stores fail closed unless they provide a noninteractive context.
extension AccountKeychain.ItemOperations {
  func withoutInteraction<T>(_ operation: () throws -> T) throws -> T {
    throw AccountFailure(code: "keychain_error", message: "无法静默访问本机钥匙串")
  }
}
