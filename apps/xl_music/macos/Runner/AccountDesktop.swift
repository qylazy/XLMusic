import AppKit
import CoreServices
import Security

/// Local playback controls for the scripting dictionaries shipped with Music
/// and Spotify. Never interpret a script, command name or URL from the caller.
enum AccountDesktop {
  enum Client: String {
    case music = "com.apple.Music"
    case spotify = "com.spotify.client"

    var label: String { self == .music ? "音乐" : "Spotify" }
    var bundleRequirement: String {
      switch self {
      case .music: return #"anchor apple and identifier "com.apple.Music""#
      case .spotify:
        return #"anchor apple generic and identifier "com.spotify.client" and certificate leaf[subject.OU] = "2FNC3A47ZF""#
      }
    }

    var unavailable: AccountFailure {
      AccountFailure(code: "unavailable", message: "请先连接本机的“\(label)”")
    }
    var denied: AccountFailure {
      AccountFailure(code: "forbidden", message: "请在“系统设置 → 隐私与安全性 → 自动化”中允许 XLMusic 控制“\(label)”")
    }

    func failure(_ number: Int32) -> AccountFailure {
      switch Int(number) {
      case errAEEventWouldRequireUserConsent, procNotFound, connectionInvalid: return unavailable
      case errAEEventNotPermitted, -10004: return denied
      case errAETimeout: return AccountFailure(code: "timeout", message: "“\(label)”未及时响应，请稍后重试")
      case errAENoSuchObject, errAEIllegalIndex: return AccountFailure.musicItemUnavailable
      case errAEEventNotHandled: return AccountFailure.unsupported
      default: return AccountFailure(code: "unavailable", message: "无法与“\(label)”通信，请检查客户端是否已登录")
      }
    }
  }

  struct Request {
    enum Command {
      case connect, status, playlists(AccountPage), tracks(String, AccountPage)
      case play(String), pause, resume, next, previous
    }

    let client: Client
    let command: Command

    var mayLaunchOrPrompt: Bool {
      if case .connect = command { return true }
      return false
    }

    init(_ method: String, provider: AccountProvider, arguments: [String: Any]) throws {
      switch provider {
      case .apple: client = .music
      case .spotify: client = .spotify
      default: throw AccountFailure.unsupported
      }
      guard arguments["provider"] as? String == provider.rawValue else { throw AccountFailure.invalidArguments }
      let id = arguments["id"] as? String ?? ""
      var fields = Set(["provider"])
      switch method {
      case "desktopConnect": command = .connect
      case "desktopStatus": command = .status
      case "desktopPlaylists", "desktopTracks":
        guard client == .music else { throw AccountFailure.unsupported }
        let page = try AccountPage(arguments)
        fields.formUnion(["offset", "limit"])
        if method == "desktopPlaylists" {
          command = .playlists(page)
        } else {
          fields.insert("id")
          command = .tracks(try Self.musicID(id, kind: "playlist"), page)
        }
      case "desktopPlay":
        fields.insert("id")
        if client == .music {
          command = .play(try Self.musicID(id, kind: "track"))
        } else {
          guard Self.spotifyID(id) else { throw AccountFailure.invalidArguments }
          command = .play(id)
        }
      case "desktopPause": command = .pause
      case "desktopResume": command = .resume
      case "desktopNext": command = .next
      case "desktopPrevious": command = .previous
      default: throw AccountFailure.unsupported
      }
      guard fields == Set(arguments.keys) else { throw AccountFailure.invalidArguments }
    }

    private static func musicID(_ value: String, kind: String) throws -> String {
      let prefix = "desktop:\(kind):"
      guard value.hasPrefix(prefix) else { throw AccountFailure.invalidArguments }
      let id = String(value.dropFirst(prefix.count))
      guard validMusicID(id) else { throw AccountFailure.invalidArguments }
      return id.uppercased()
    }

    static func validMusicID(_ id: String) -> Bool {
      id.utf8.count == 16 && id.utf8.allSatisfy { (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }
        && id != "0000000000000000"
    }

    static func spotifyID(_ id: String) -> Bool {
      id.utf8.count == 22 && id.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }
    }
  }

  private static let musicQueue = DispatchQueue(label: "com.xinglanzhenke.xlmusic.desktop.music", qos: .userInitiated)
  private static let spotifyQueue = DispatchQueue(label: "com.xinglanzhenke.xlmusic.desktop.spotify", qos: .userInitiated)

  @MainActor
  static func handle(_ method: String, provider: AccountProvider, arguments: [String: Any]) async throws -> Any? {
    let request = try Request(method, provider: provider, arguments: arguments)
    let client = request.client
    let application: NSRunningApplication
    if let app = NSRunningApplication.runningApplications(withBundleIdentifier: client.rawValue).first {
      application = app
    } else {
      guard request.mayLaunchOrPrompt else { throw client.unavailable }
      guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: client.rawValue) else {
        throw AccountFailure(code: "not_found", message: "未找到“\(client.label)”，请先安装官方客户端")
      }
      try await Task.detached(priority: .userInitiated) {
        try validate(url, client: client)
      }.value
      let configuration = NSWorkspace.OpenConfiguration()
      configuration.activates = false
      configuration.addsToRecentItems = false
      configuration.allowsRunningApplicationSubstitution = false
      configuration.promptsUserIfNeeded = false
      do {
        application = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
      } catch {
        throw AccountFailure(code: "unavailable", message: "请打开“\(client.label)”并登录后再连接")
      }
    }
    guard application.bundleIdentifier == client.rawValue, !application.isTerminated,
          application.processIdentifier > 0, let url = application.bundleURL else { throw client.unavailable }
    let pid = application.processIdentifier
    // Both permission preflight and Apple event replies can block. Serialize
    // per client away from the UI thread, including when awaiting consent.
    let queue = client == .music ? musicQueue : spotifyQueue
    return try await withCheckedThrowingContinuation { continuation in
      queue.async {
        continuation.resume(with: Result {
          try validate(url, client: client, running: true)
          let target = Descriptor(processIdentifier: pid)
          if request.mayLaunchOrPrompt {
            let error = AEDeterminePermissionToAutomateTarget(target.aeDesc, kAECoreSuite, kAEGetData, true)
            guard error == noErr else { throw client.failure(error) }
          }
          return try Session(request: request, target: target) { event in
            do {
              return try event.sendEvent(options: silentSend, timeout: 4)
            } catch {
              throw client.failure(Int32(clamping: (error as NSError).code))
            }
          }.perform()
        })
      }
    }
  }

  static let silentSend: NSAppleEventDescriptor.SendOptions = [
    .waitForReply, .neverInteract, .init(rawValue: UInt(kAEDoNotPromptForUserConsent)),
  ]

  static func validate(_ url: URL, client: Client, running: Bool = false) throws {
    var requirement: SecRequirement?
    var code: SecStaticCode?
    let flags = SecCSFlags(rawValue: running ? kSecCSDoNotValidateResources : 0)
    guard url.isFileURL,
          SecRequirementCreateWithString(client.bundleRequirement as CFString, [], &requirement) == errSecSuccess,
          let requirement, SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess,
          let code, SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else {
      throw AccountFailure(code: "forbidden", message: "无法验证“\(client.label)”的签名，请使用官方客户端")
    }
  }

  typealias Descriptor = NSAppleEventDescriptor
  typealias Row = [String: Any]

  /// The transport is injectable so tests can exercise every path without
  /// launching apps, prompting for consent or sending even a single event.
  struct Session {
    let request: Request
    let target: Descriptor
    let send: (Descriptor) throws -> Descriptor
    private var client: Client { request.client }

    func perform() throws -> Row? {
      let suite = client == .music ? code("hook") : code("spfy")
      switch request.command {
      case .status, .connect: return try status()
      case .playlists(let page): return try library(page, playlist: nil)
      case .tracks(let id, let page):
        return try library(page, playlist: resolve(code("cPly"), id: id))
      case .play(let id):
        if client == .music {
          let track = try resolve(code("cTrk"), id: id)
          try event(suite, code("Play"), object: track)
        } else {
          try event(suite, code("PCtx"), object: Descriptor(string: "spotify:track:\(id)"))
        }
      case .pause: try event(suite, code("Paus"))
      case .resume: try event(suite, code("Play"))
      case .next: try event(suite, code("Next"))
      case .previous: try event(suite, code("Prev"))
      }
      return nil
    }

    @discardableResult
    private func event(_ suite: OSType, _ command: OSType, object: Descriptor? = nil, each: OSType? = nil) throws -> Descriptor? {
      let event = Descriptor(eventClass: suite, eventID: command, targetDescriptor: target,
                             returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
      if let object { event.setParam(object, forKeyword: AEKeyword(keyDirectObject)) }
      if let each { event.setParam(Descriptor(typeCode: each), forKeyword: AEKeyword(keyAEObjectClass)) }
      let reply = try send(event)
      if let error = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value, error != 0 {
        throw client.failure(error)
      }
      return reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))
    }

    private func get(_ object: Descriptor) throws -> Descriptor {
      guard let result = try event(kAECoreSuite, kAEGetData, object: object) else {
        throw AccountFailure.musicItemUnavailable
      }
      return result
    }

    private func status() throws -> Row {
      let state = try get(property("pPlS"))
      let name: String
      switch state.enumCodeValue {
      case code("kPSS"): return ["state": "stopped"]
      case code("kPSp"): name = "paused"
      case code("kPSP"), code("kPSF"), code("kPSR"): name = "playing"
      default: throw client.unavailable
      }

      var result: Row = ["state": name]
      do {
        let current = try property("pTrk")
        let idField = client == .music ? "pPIS" : "ID  "
        let rawID = try get(property(idField, of: current)).stringValue ?? ""
        let title = try get(property("pnam", of: current)).stringValue ?? ""
        guard !title.isEmpty else { return result }
        var track: Row = ["name": title]
        if client == .music {
          guard Request.validMusicID(rawID) else { return result }
          track["id"] = "desktop:track:\(rawID.uppercased())"
        } else {
          let prefix = "spotify:track:"
          let id = rawID.hasPrefix(prefix) ? String(rawID.dropFirst(prefix.count)) : rawID
          guard Request.spotifyID(id) else { return result }
          track["id"] = id
          if let artwork = try? get(property("aUrl", of: current)).stringValue,
             artwork.range(of: #"^https://i\.scdn\.co/image/[0-9a-f]{40}\z"#, options: .regularExpression) != nil {
            track["coverUrl"] = artwork
          }
        }
        track["subtitle"] = (try? get(property("pArt", of: current)).stringValue) ?? ""
        track["album"] = try? get(property("pAlb", of: current)).stringValue
        if let value = try? get(property("pDur", of: current)).doubleValue {
          track["durationMs"] = duration(value)
        }
        // A song may change while reading separate properties.
        if try get(property(idField, of: current)).stringValue == rawID {
          result["track"] = track
        }
      } catch let error as AccountFailure where error.code == "not_found" {
        // The app may be starting up or between songs.
      }
      return result
    }

    private func duration(_ value: Double) -> Int? {
      // Spotify's dictionary says seconds, but its client sends integer milliseconds.
      let ms = client == .spotify ? value : value * 1_000
      guard ms.isFinite, ms >= 1, ms <= 86_400_000 else { return nil }
      return Int(ms.rounded())
    }

    /// Fetch only the columns displayed in XLMusic, and only for one page.
    /// This avoids sending an event per cell and avoids reading account fields.
    private func library(_ page: AccountPage, playlist: Descriptor?) throws -> Row {
      let isTrack = playlist != nil
      let kind = isTrack ? code("cTrk") : code("cPly")
      let parent = playlist ?? .null()
      guard let count = try event(kAECoreSuite, kAECountElements, object: parent, each: kind)?.int32Value,
            count >= 0 else { throw client.unavailable }
      let end = min(page.offset + page.limit, Int(count))
      guard page.offset < end else { return ["items": [Row](), "hasMore": false] }
      let range = try range(kind, in: parent, start: page.offset + 1, stop: end)
      let length = end - page.offset
      func column(_ key: String) throws -> [Descriptor] {
        let values = try get(property(key, of: range))
        if values.descriptorType != typeAEList && length == 1 { return [values] }
        guard values.numberOfItems == length else { throw libraryChanged }
        return try (1...length).map {
          guard let value = values.atIndex($0) else { throw libraryChanged }
          return value
        }
      }
      let ids = try column("pPIS").map(\.stringValue)
      let titles = try column("pnam")
      let artists = isTrack ? try column("pArt") : []
      let albums = isTrack ? try column("pAlb") : []
      let durations = isTrack ? try column("pDur") : []
      guard try column("pPIS").map(\.stringValue) == ids else { throw libraryChanged }
      let items = try ids.indices.map { index -> Row in
        guard let id = ids[index], Request.validMusicID(id),
              let title = titles[index].stringValue, !title.isEmpty else { throw libraryChanged }
        let prefix = isTrack ? "desktop:track:" : "desktop:playlist:"
        var row: Row = ["id": prefix + id.uppercased(), "name": title, "subtitle": ""]
        if isTrack {
          row["subtitle"] = artists[index].stringValue ?? ""
          row["album"] = albums[index].stringValue
          row["durationMs"] = duration(durations[index].doubleValue)
        }
        return row
      }
      return ["items": items, "hasMore": end < Int(count)]
    }

    private var libraryChanged: AccountFailure {
      AccountFailure(code: "unavailable", message: "本机音乐资料库有变化，请重新载入歌单")
    }

    private func resolve(_ kind: OSType, id: String) throws -> Descriptor {
      guard let examined = Descriptor(descriptorType: typeObjectBeingExamined, data: nil) else {
        throw client.unavailable
      }
      let test = try record(typeCompDescriptor, [
        keyAEObject1: try property("pPIS", of: examined),
        keyAEObject2: Descriptor(string: id),
        keyAECompOperator: Descriptor(enumCode: OSType(kAEEquals)),
      ])
      let result = try get(specifier(kind, container: .null(), form: formTest, data: test))
      let match = result.descriptorType == typeAEList ? result.atIndex(1) : result
      guard let match, match.descriptorType == typeObjectSpecifier else { throw AccountFailure.musicItemUnavailable }
      return match
    }

    private func range(_ kind: OSType, in parent: Descriptor, start: Int, stop: Int) throws -> Descriptor {
      guard let container = Descriptor(descriptorType: typeCurrentContainer, data: nil) else { throw client.unavailable }
      func index(_ n: Int) throws -> Descriptor {
        try specifier(kind, container: container, form: formAbsolutePosition, data: Descriptor(int32: Int32(n)))
      }
      let bounds = try record(typeRangeDescriptor, [
        Int(keyAERangeStart): try index(start), Int(keyAERangeStop): try index(stop),
      ])
      return try specifier(kind, container: parent, form: formRange, data: bounds)
    }

    private func property(_ field: String, of parent: Descriptor = .null()) throws -> Descriptor {
      try specifier(OSType(cProperty), container: parent, form: formPropertyID, data: Descriptor(typeCode: code(field)))
    }

    private func specifier(_ kind: OSType, container: Descriptor, form: Int, data: Descriptor) throws -> Descriptor {
      try record(typeObjectSpecifier, [
        keyAEDesiredClass: Descriptor(typeCode: kind),
        keyAEContainer: container,
        keyAEKeyForm: Descriptor(enumCode: OSType(form)),
        keyAEKeyData: data,
      ])
    }

    private func record(_ type: DescType, _ fields: [Int: Descriptor]) throws -> Descriptor {
      let record = Descriptor.record()
      for (key, field) in fields { record.setDescriptor(field, forKeyword: AEKeyword(key)) }
      guard let value = record.coerce(toDescriptorType: type) else { throw client.unavailable }
      return value
    }
  }
}

private func code(_ literal: String) -> OSType {
  literal.utf8.reduce(0) { ($0 << 8) | OSType($1) }
}
