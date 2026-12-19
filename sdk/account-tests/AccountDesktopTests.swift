import AppKit
import CoreServices

@main
enum AccountDesktopTests {
  typealias D = NSAppleEventDescriptor
  typealias Request = AccountDesktop.Request
  typealias Session = AccountDesktop.Session
  typealias Row = AccountDesktop.Row

  static func main() throws {
    try arguments()
    try commands()
    try state()
    try playlists()
    try tracksAndPlayback()
    try errors()
    try entitlements()
    print("PASS: Mac Music and Spotify permissions, player metadata, library paging and playback events (offline)")
  }

  private static func check(_ ok: Bool, _ reason: String) {
    if !ok { fatalError(reason) }
  }

  private static func rejects(_ code: String, _ action: () throws -> Void) throws {
    do {
      try action()
      fatalError("Expected \(code)")
    } catch let error as AccountFailure {
      check(error.code == code, "Expected \(code), received \(error.code)")
    }
  }

  private static func request(_ method: String, _ provider: AccountProvider = .apple,
                              _ extra: Row = [:]) throws -> Request {
    try Request(method, provider: provider, arguments: extra.merging(["provider": provider.rawValue]) { a, _ in a })
  }

  private static func session(_ request: Request, _ send: @escaping (D) throws -> D) -> Session {
    // A null target and an injected transport keep all tests offline.
    Session(request: request, target: .null(), send: send)
  }

  private static func reply(_ object: D? = nil, error: Int32 = 0) -> D {
    let result = D(eventClass: kCoreEventClass, eventID: kAEAnswer, targetDescriptor: .null(),
                   returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    if let object { result.setParam(object, forKeyword: AEKeyword(keyDirectObject)) }
    if error != 0 { result.setParam(D(int32: error), forKeyword: AEKeyword(keyErrorNumber)) }
    return result
  }

  private static func code(_ str: String) -> OSType {
    str.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
  }

  private static func direct(_ event: D) -> D {
    event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))!
  }

  private static func strings(_ values: [String]) -> D {
    let items = D.list()
    for value in values { items.insert(D(string: value), at: 0) }
    return items
  }

  private static func field(_ event: D) -> OSType {
    check(event.eventClass == kAECoreSuite && event.eventID == kAEGetData, "Expected a property read")
    let object = direct(event)
    check(object.descriptorType == typeObjectSpecifier, "Malformed event object")
    check(object.forKeyword(AEKeyword(keyAEKeyForm))?.enumCodeValue == OSType(formPropertyID), "Invalid field")
    return object.forKeyword(AEKeyword(keyAEKeyData))!.typeCodeValue
  }

  private static func arguments() throws {
    for platform in [AccountProvider.netease, .kugou, .soda, .qq] {
      try rejects("unsupported") { _ = try request("desktopConnect", platform) }
    }
    for platform in [AccountProvider.apple, .spotify] {
      check(try request("desktopConnect", platform).mayLaunchOrPrompt, "Connect must be explicit")
      check(try !request("desktopStatus", platform).mayLaunchOrPrompt, "Status cannot prompt")
      try rejects("invalid_arguments") { _ = try request("desktopStatus", platform, ["ask": true]) }
      try rejects("invalid_arguments") { _ = try request("desktopConnect", platform, ["provider": "other"]) }
      try rejects("unsupported") { _ = try request("desktopDeletePlaylist", platform) }
      for id in ["", "../anything", "https://example.com/", "desktop:playlist:AB12345678ABCDEF",
                 "a\"\nplay", "spotify:track:abcdefghijklmnop123456", "desktop:track:0000000000000000"] {
        try rejects("invalid_arguments") { _ = try request("desktopPlay", platform, ["id": id]) }
      }
    }
    try rejects("unsupported") { _ = try request("desktopPlaylists", .spotify) }
    try rejects("unsupported") { _ = try request("desktopTracks", .spotify) }
    for params: Row in [["offset": 0, "limit": true], ["offset": -1, "limit": 100], ["offset": 1, "limit": 101],
                        ["offset": Int32.max, "limit": 1], ["offset": 0, "limit": 1.0]] {
      try rejects("invalid_arguments") { _ = try request("desktopPlaylists", .apple, params) }
    }
    check(AccountDesktop.silentSend.rawValue & UInt(kAEDoNotPromptForUserConsent) != 0, "Implicit permission prompts")
    check(AccountDesktop.silentSend.contains(.neverInteract), "Silent events must remain in background")
  }

  private static func commands() throws {
    for platform in [AccountProvider.apple, .spotify] {
      for (method, id) in [("desktopPause", "Paus"), ("desktopResume", "Play"),
                           ("desktopPrevious", "Prev"), ("desktopNext", "Next")] {
        let action = try request(method, platform)
        check(!action.mayLaunchOrPrompt, "Playback tried to start a new session")
        var calls = 0
        let result = try session(action) { event in
          calls += 1
          check(event.eventClass == code(platform == .apple ? "hook" : "spfy") &&
                event.eventID == code(id), "Wrong event")
          check(event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) == nil, "Unexpected identifier")
          return reply()
        }.perform()
        check(calls == 1 && result == nil, "Expected one playback event")
      }
    }
    let action = try request("desktopPlay", .spotify, ["id": "abcdefghijklmnop123456"])
    _ = try session(action) { event in
      check(event.eventClass == code("spfy") && event.eventID == code("PCtx"), "Wrong Spotify play command")
      check(direct(event).stringValue == "spotify:track:abcdefghijklmnop123456", "Wrong Spotify URI")
      return reply()
    }.perform()
  }

  private static func state() throws {
    for platform in [AccountProvider.apple, .spotify] {
      let action = try request("desktopStatus", platform)
      var phase = "kPSP"
      var changed = false
      var observedID = false
      var artwork = "https://i.scdn.co/image/" + String(repeating: "a", count: 40)
      let player = session(action) { event in
        let key = field(event)
        if key == code("pPlS") { return reply(D(enumCode: code(phase))) }
        let track = direct(event).forKeyword(AEKeyword(keyAEContainer))
        check(track?.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue == code("pTrk"), "Expected current track")
        switch key {
        case code(platform == .apple ? "pPIS" : "ID  "):
          if changed && observedID { return reply(D(string: "other")) }
          observedID = true
          return reply(D(string: platform == .apple ? "AAEEDDBBEEFF0033" : "spotify:track:abcdefghijklmnop123456"))
        case code("pnam"): return reply(D(string: "Title"))
        case code("pArt"): return reply(D(string: "Artist"))
        case code("pAlb"): return reply(D(string: "Album"))
        case code("pDur"): return reply(platform == .apple ? D(double: 202.521) : D(int32: 202521))
        case code("aUrl"):
          check(platform == .spotify, "Music was asked for an artwork URL")
          return reply(D(string: artwork))
        default: fatalError("Unexpected property")
        }
      }
      let snapshot = try player.perform()
      let row = snapshot?["track"] as? Row
      check(snapshot?["state"] as? String == "playing", "Missing playback state")
      check(row?["id"] as? String == (platform == .apple ? "desktop:track:AAEEDDBBEEFF0033" : "abcdefghijklmnop123456"),
            "Invalid current track ID")
      check(row?["durationMs"] as? Int == 202521 && row?["album"] as? String == "Album", "Lost duration or album")
      check(row?["name"] as? String == "Title" && row?["subtitle"] as? String == "Artist", "Lost title or artist")
      check(row?["coverUrl"] as? String == (platform == .apple ? nil : artwork), "Artwork URL mismatch")
      phase = "kPSp"
      artwork = "https://untrusted.example/image/anything"
      let paused = try player.perform()
      check(paused?["state"] as? String == "paused", "Paused state lost")
      check((paused?["track"] as? Row)?["coverUrl"] == nil, "Untrusted artwork URL leaked")
      observedID = false
      changed = true
      check(try player.perform()?["track"] == nil, "Mixed metadata from different songs")
      phase = "kPSS"
      let stopped = try player.perform()
      check(stopped?["state"] as? String == "stopped" && stopped?["track"] == nil, "Missing idle state")
    }
  }

  private static func playlists() throws {
    let action = try request("desktopPlaylists", .apple, ["offset": 2, "limit": 2])
    var count: Int32 = 5
    var idReads = 0
    var changed = false
    let library = session(action) { event in
      if event.eventID == kAECountElements {
        check(event.paramDescriptor(forKeyword: AEKeyword(keyAEObjectClass))?.typeCodeValue == code("cPly"), "Count kind")
        return reply(D(int32: count))
      }
      let container = direct(event).forKeyword(AEKeyword(keyAEContainer))!
      let range = container.forKeyword(AEKeyword(keyAEKeyData))!
      check(range.descriptorType == typeRangeDescriptor, "Missing range descriptor")
      let start = range.forKeyword(keyAERangeStart)?.forKeyword(AEKeyword(keyAEKeyData))?.int32Value
      let stop = range.forKeyword(keyAERangeStop)?.forKeyword(AEKeyword(keyAEKeyData))?.int32Value
      check(start == 3 && stop == 4, "Incorrect range")
      if field(event) == code("pPIS") {
        idReads += 1
        if changed && idReads == 2 { return reply(strings(["3333333333333333", "2222222222222222"])) }
        return reply(strings(["1111111111111111", "2222222222222222"]))
      }
      check(field(event) == code("pnam"), "Unexpected playlist field")
      return reply(strings(["Playlist 1", "Playlist 2"]))
    }
    let result = try library.perform()
    let items = result?["items"] as? [Row]
    check(items?.count == 2 && result?["hasMore"] as? Bool == true, "Broken pagination")
    check(items?[0]["id"] as? String == "desktop:playlist:1111111111111111", "Invalid playlist ID")
    check(items?[1]["name"] as? String == "Playlist 2", "Lost titles")
    count = 4
    check(try library.perform()?["hasMore"] as? Bool == false, "Extra page at end")
    idReads = 0
    changed = true
    try rejects("unavailable") { _ = try library.perform() }
    count = 2
    check(try (library.perform()?["items"] as? [Row])?.count == 0, "Out of range should be empty")
  }

  private static func tracksAndPlayback() throws {
    let playlist = "desktop:playlist:1111111111111111"
    let rows = try request("desktopTracks", .apple, ["id": playlist, "offset": 0, "limit": 10])
    let play = try request("desktopPlay", .apple, ["id": "desktop:track:2222222222222222"])
    for (request, listing) in [(rows, true), (play, false)] {
      var matched: D?
      var played = false
      let result = try session(request) { event in
        let object = direct(event)
        if matched == nil {
          let test = object.forKeyword(AEKeyword(keyAEKeyData))!
          check(test.descriptorType == typeCompDescriptor, "Expected exact-ID filter")
          let property = test.forKeyword(AEKeyword(keyAEObject1))?.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue
          check(property == code("pPIS"), "Music IDs must be persistent")
          let id = test.forKeyword(AEKeyword(keyAEObject2))?.stringValue
          check(id == (listing ? "1111111111111111" : "2222222222222222"), "Invalid Music identifier")
          matched = object
          let list = D.list()
          list.insert(object, at: 0)
          return reply(list)
        }
        if listing {
          if event.eventID == kAECountElements {
            check(object.data == matched?.data, "Wrong playlist")
            return reply(D(int32: 1))
          }
          switch field(event) {
          case code("pPIS"): return reply(strings(["2222222222222222"]))
          case code("pnam"): return reply(strings(["Song"]))
          case code("pArt"): return reply(strings(["Artist"]))
          case code("pAlb"): return reply(strings(["Album"]))
          case code("pDur"): return reply(D(double: 5.25))
          default: fatalError("Unexpected field")
          }
        } else {
          check(event.eventClass == code("hook") && event.eventID == code("Play"), "Wrong Music command")
          check(object.data == matched?.data, "Wrong Music target")
          played = true
          return reply()
        }
      }.perform()
      check(listing != played, "Only explicit play can start music")
      if listing {
        let item = (result?["items"] as? [Row])?.first
        check(item?["id"] as? String == "desktop:track:2222222222222222", "Invalid Music ID")
        check(item?["durationMs"] as? Int == 5250 && item?["album"] as? String == "Album", "Lost metadata")
      }
    }
    try rejects("not_found") { _ = try session(play) { _ in reply(D.list()) }.perform() }
  }

  private static func errors() throws {
    let action = try request("desktopConnect", .spotify)
    for (number, name) in [(-1743, "forbidden"), (-1744, "unavailable"), (-1712, "timeout"), (-600, "unavailable")] {
      try rejects(name) {
        _ = try session(action) { _ in reply(error: Int32(number)) }.perform()
      }
    }
  }

  private static func entitlements() throws {
    let runner = URL(fileURLWithPath: CommandLine.arguments[1])
    let expected = [
      "com.apple.Music": ["com.apple.Music.library.read", "com.apple.Music.playback"],
      "com.spotify.client": ["com.spotify.library", "com.spotify.playback"],
    ]
    for name in ["Release", "DebugProfile", "Worker"] {
      let plist = try Data(contentsOf: runner.appendingPathComponent("\(name).entitlements"))
      let entitlements = try PropertyListSerialization.propertyList(from: plist, format: nil) as! Row
      let host = name != "Worker"
      check(entitlements["com.apple.security.temporary-exception.apple-events"] == nil, "Temporary scripting exception")
      check((entitlements["com.apple.security.automation.apple-events"] as? Bool ?? false) == host, "Wrong host scopes")
      check(entitlements["com.apple.security.scripting-targets"] as? [String: [String]] == (host ? expected : nil), "Scripting scope")
    }
  }
}
