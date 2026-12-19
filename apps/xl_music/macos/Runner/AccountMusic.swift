import Foundation
import MusicKit

enum AccountMusicID: Equatable {
  enum CatalogKind: String {
    case playlist = "catalog-playlist"
    case song = "catalog-song"
    case musicVideo = "catalog-video"
  }

  case unqualified(MusicItemID)
  case catalog(CatalogKind, MusicItemID)

  init(_ value: String) throws {
    guard value.utf8.count <= 512 else { throw AccountFailure.invalidArguments }
    let parts = value.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
    guard let id = parts.last, Self.isValid(String(id)) else { throw AccountFailure.invalidArguments }
    if parts.count == 1 {
      self = .unqualified(MusicItemID(String(id)))
    } else if let kind = CatalogKind(rawValue: String(parts[0])) {
      self = .catalog(kind, MusicItemID(String(id)))
    } else {
      throw AccountFailure.invalidArguments
    }
  }

  static func catalogValue(_ kind: CatalogKind, _ id: MusicItemID) -> String? {
    let value = "\(kind.rawValue):\(id.rawValue)"
    guard value.utf8.count <= 512, isValid(id.rawValue) else { return nil }
    return value
  }

  private static func isValid(_ id: String) -> Bool {
    // IDs may contain unreserved ASCII characters. Reject URL syntax and dot segments.
    !id.isEmpty && id != "." && id != ".." && id.utf8.allSatisfy {
      switch $0 {
      case 45, 46, 48...57, 65...90, 95, 97...122, 126: return true
      default: return false
      }
    }
  }
}

struct AccountMusicPage {
  private var remainingOffset: Int
  private let limit: Int
  private var items = [[String: String]]()
  private var hasMore = false

  init(_ page: AccountPage) {
    remainingOffset = page.offset
    limit = page.limit
  }

  // The cursor counts only rows the channel can display. Keep looking for one extra row.
  mutating func append(_ row: [String: String]) -> Bool {
    if remainingOffset > 0 {
      remainingOffset -= 1
    } else if items.count < limit {
      items.append(row)
    } else {
      hasMore = true
    }
    return hasMore
  }

  var response: [String: Any] { ["items": items, "hasMore": hasMore] }
}

@MainActor
final class AccountMusic {
  static let likesUnavailable = AccountFailure(
    code: "unsupported", message: "Apple Music 的公开接口无法列出所有收藏歌曲，也未提供系统收藏歌单的标识")

  private let tokenProvider = DefaultMusicTokenProvider()
  private var configurationCheck: Task<Bool, Never>?
  private var playbackCommand: Task<Void, Error>?

  func status(requestAuthorization: Bool = false) async -> String {
    guard #available(macOS 14.0, *) else { return "unavailable" }
    var status = MusicAuthorization.currentStatus
    if status == .authorized || status == .notDetermined {
      guard await isConfigured() else { return "unavailable" }
      status = MusicAuthorization.currentStatus
    }
    if requestAuthorization && status == .notDetermined {
      status = await MusicAuthorization.request()
    }
    switch status {
    case .authorized: return "authorized"
    case .denied: return "denied"
    case .notDetermined: return "notDetermined"
    case .restricted: return "restricted"
    @unknown default: return "unavailable"
    }
  }

  static func failure(for error: Error) -> AccountFailure {
    switch error as? MusicTokenRequestError {
    case .permissionDenied, .userTokenRevoked, .userNotSignedIn, .privacyAcknowledgementRequired:
      return .musicUnauthorized
    case .developerTokenRequestFailed:
      return .musicUnavailable
    default:
      break
    }
    if #available(macOS 14.0, *), error as? MusicLibrary.Error == .permissionDenied {
      return .musicUnauthorized
    }
    if let response = error as? MusicDataRequest.Error, response.status == 401 {
      return .musicUnauthorized
    }
    return AccountFailure(code: "apple_music_error", message: "Apple Music 请求失败")
  }

  @available(macOS 14.0, *)
  func playlists(_ page: AccountPage) async throws -> [String: Any] {
    try await requireAuthorization()
    var request = MusicLibraryRequest<Playlist>()
    request.sort(by: \.name, ascending: true)
    request.offset = page.offset
    request.limit = page.limit + 1
    let playlists = try await request.response().items
    try checkAuthorization()
    let items = playlists.prefix(page.limit).map {
      Self.artworkRow(id: $0.id.rawValue, name: $0.name, subtitle: $0.curatorName ?? "", artwork: $0.artwork)
    }
    return ["items": items, "hasMore": playlists.count > page.limit || playlists.hasNextBatch]
  }

  func likes(_: AccountPage) throws -> [String: Any] {
    try checkAuthorization()
    throw Self.likesUnavailable
  }

  @available(macOS 14.0, *)
  func search(_ query: String, page: AccountPage, artists: Bool) async throws -> [String: Any] {
    try await requireAuthorization()
    var request = MusicCatalogSearchRequest(term: query, types: artists ? [Artist.self] : [Song.self])
    request.offset = page.offset
    request.limit = min(page.limit, 10)
    let response = try await request.response()
    try checkAuthorization()
    if artists {
      let results = response.artists
      let items = results.map {
        Self.artworkRow(id: $0.id.rawValue, name: $0.name, subtitle: "", artwork: $0.artwork)
      }
      return ["items": items, "hasMore": results.hasNextBatch]
    }
    let songs = response.songs
    let items = songs.compactMap { Self.trackRow(.song($0), catalog: true) }
    return ["items": items, "hasMore": songs.hasNextBatch]
  }

  @available(macOS 14.0, *)
  func recommendations(_ page: AccountPage) async throws -> [String: Any] {
    try await requireAuthorization()
    let request = MusicPersonalRecommendationsRequest()
    var groups: MusicItemCollection<MusicPersonalRecommendation>? = try await request.response().recommendations
    var result = AccountMusicPage(page)
    var seen = Set<MusicItemID>()
    while let recommendations = groups {
      for recommendation in recommendations {
        var contents: MusicItemCollection<MusicPersonalRecommendation.Item>? = recommendation.items
        while let items = contents {
          for item in items {
            guard case let .playlist(playlist) = item,
                  let row = Self.personalMixRow(playlist), seen.insert(playlist.id).inserted else { continue }
            if result.append(row) {
              try checkAuthorization()
              return result.response
            }
          }
          contents = try await nextBatch(after: items)
        }
      }
      groups = try await nextBatch(after: recommendations)
    }
    try checkAuthorization()
    return result.response
  }

  static func personalMixRow(_ playlist: Playlist) -> [String: String]? {
    guard playlist.kind == .personalMix, let id = AccountMusicID.catalogValue(.playlist, playlist.id) else { return nil }
    return artworkRow(id: id, name: playlist.name, subtitle: playlist.curatorName ?? "", artwork: playlist.artwork)
  }

  @available(macOS 14.0, *)
  func tracks(in id: AccountMusicID, page: AccountPage) async throws -> [String: Any] {
    try await requireAuthorization()
    var batch: MusicItemCollection<Track>?
    let useCatalogIDs: Bool
    switch id {
    case .unqualified(let id):
      var request = MusicLibraryRequest<Playlist>()
      request.filter(matching: \.id, equalTo: id)
      request.limit = 1
      guard let playlist = try await request.response().items.first else {
        throw AccountFailure.musicItemUnavailable
      }
      try checkAuthorization()
      batch = try await playlist.with(.tracks, preferredSource: .library).tracks
      useCatalogIDs = false
    case .catalog(.playlist, let id):
      var request = MusicCatalogResourceRequest<Playlist>(matching: \.id, equalTo: id)
      request.properties = [.tracks]
      guard let playlist = try await request.response().items.first else {
        throw AccountFailure.musicItemUnavailable
      }
      batch = playlist.tracks
      useCatalogIDs = true
    default:
      throw AccountFailure.invalidArguments
    }

    var result = AccountMusicPage(page)
    while let tracks = batch {
      for track in tracks {
        guard let row = Self.trackRow(track, catalog: useCatalogIDs) else { continue }
        if result.append(row) {
          try checkAuthorization()
          return result.response
        }
      }
      batch = try await nextBatch(after: tracks)
    }
    try checkAuthorization()
    return result.response
  }

  static func trackRow(_ track: Track, catalog: Bool) -> [String: String]? {
    var id = track.id.rawValue
    if catalog {
      let kind: AccountMusicID.CatalogKind
      switch track {
      case .song: kind = .song
      case .musicVideo: kind = .musicVideo
      @unknown default: return nil
      }
      guard let value = AccountMusicID.catalogValue(kind, track.id) else { return nil }
      id = value
    }
    var row = artworkRow(id: id, name: track.title, subtitle: track.artistName, artwork: track.artwork)
    if let album = track.albumTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !album.isEmpty {
      row["album"] = album
    }
    if let seconds = track.duration, seconds.isFinite, seconds > 0, seconds <= 86_400 {
      row["durationMs"] = String(Int((seconds * 1_000).rounded()))
    }
    return row
  }

  private static func artworkRow(id: String, name: String, subtitle: String, artwork: Artwork?) -> [String: String] {
    var row = ["id": id, "name": name, "subtitle": subtitle]
    row["coverUrl"] = artworkURL(artwork)
    return row
  }

  private static func artworkURL(_ artwork: Artwork?) -> String? {
    guard let url = artwork?.url(width: 300, height: 300),
          url.absoluteString.utf8.count <= 512,
          var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
          components.scheme == "https",
          let host = components.host, artworkHosts.contains(host),
          components.port == nil || components.port == 443,
          components.user == nil, components.password == nil,
          components.percentEncodedQuery == nil, components.fragment == nil else { return nil }

    let path = components.percentEncodedPath
    guard let separator = path.lastIndex(of: "/") else { return nil }
    // MusicKit may fill the size and leave the crop and format placeholders.
    let filename = path[path.index(after: separator)...]
      .replacingOccurrences(of: "%7Bc%7D", with: "bb")
      .replacingOccurrences(of: "%7Bf%7D", with: "jpg")
    let thumbnailPath = String(path[...separator]) + filename
    guard thumbnailPath.range(of: artworkPath, options: .regularExpression) != nil else { return nil }

    components.percentEncodedPath = thumbnailPath
    return components.string
  }

  private static let artworkHosts: Set<String> = [
    "is1-ssl.mzstatic.com", "is2-ssl.mzstatic.com", "is3-ssl.mzstatic.com",
    "is4-ssl.mzstatic.com", "is5-ssl.mzstatic.com",
  ]
  private static let artworkPath = #"^/image/thumb/(?:[A-Za-z0-9_-][A-Za-z0-9_.-]*/)+300x300(?:bb)?\.(?:jpg|jpeg|png)$"#

  @available(macOS 14.0, *)
  func play(_ id: AccountMusicID) async throws {
    try await performPlayback {
      try await self.requireAuthorization()
      let track = try await self.track(for: id)
      try self.checkAuthorization()
      let player = ApplicationMusicPlayer.shared
      player.queue = .init(for: [track])
      try await player.play()
    }
  }

  @available(macOS 14.0, *)
  func pause() async throws {
    try await performPlayback { ApplicationMusicPlayer.shared.pause() }
  }

  @available(macOS 14.0, *)
  func resume() async throws {
    try await performPlayback {
      try await self.requireAuthorization()
      try await ApplicationMusicPlayer.shared.play()
    }
  }

  private func isConfigured() async -> Bool {
    if let configurationCheck { return await configurationCheck.value }
    let tokenProvider = self.tokenProvider
    let check = Task {
      guard let token = try? await tokenProvider.developerToken(options: []) else { return false }
      return !token.isEmpty
    }
    configurationCheck = check
    defer { configurationCheck = nil }
    return await check.value
  }

  private func requireAuthorization() async throws {
    try checkAuthorization()
    guard await isConfigured() else { throw AccountFailure.musicUnavailable }
    try checkAuthorization()
  }

  private func checkAuthorization() throws {
    guard MusicAuthorization.currentStatus == .authorized else { throw AccountFailure.musicUnauthorized }
  }

  private func nextBatch<Item: MusicItem & Decodable>(
    after items: MusicItemCollection<Item>
  ) async throws -> MusicItemCollection<Item>? {
    guard items.hasNextBatch else { return nil }
    try checkAuthorization()
    return try await items.nextBatch()
  }

  @available(macOS 14.0, *)
  private func track(for id: AccountMusicID) async throws -> Track {
    switch id {
    case .catalog(let kind, let id):
      if let track = try await catalogTrack(kind, id: id) { return track }
    case .unqualified(let id):
      if let track = try await libraryOrLegacyTrack(for: id) { return track }
    }
    throw AccountFailure.musicItemUnavailable
  }

  @available(macOS 14.0, *)
  private func libraryOrLegacyTrack(for id: MusicItemID) async throws -> Track? {
    var songs = MusicLibraryRequest<Song>()
    songs.filter(matching: \.id, equalTo: id)
    songs.limit = 1
    if let song = try await songs.response().items.first { return .song(song) }

    try checkAuthorization()
    var videos = MusicLibraryRequest<MusicVideo>()
    videos.filter(matching: \.id, equalTo: id)
    videos.limit = 1
    if let video = try await videos.response().items.first { return .musicVideo(video) }

    // Playlist entries may have catalog IDs for music the user hasn't added to their library.
    guard id.rawValue.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
    if let song = try await catalogTrack(.song, id: id) { return song }
    return try await catalogTrack(.musicVideo, id: id)
  }

  private func catalogTrack(_ kind: AccountMusicID.CatalogKind, id: MusicItemID) async throws -> Track? {
    try checkAuthorization()
    switch kind {
    case .song:
      let request = MusicCatalogResourceRequest<Song>(matching: \.id, equalTo: id)
      return try await request.response().items.first.map(Track.song)
    case .musicVideo:
      let request = MusicCatalogResourceRequest<MusicVideo>(matching: \.id, equalTo: id)
      return try await request.response().items.first.map(Track.musicVideo)
    case .playlist:
      throw AccountFailure.invalidArguments
    }
  }

  private func performPlayback(_ operation: @escaping @MainActor () async throws -> Void) async throws {
    let previous = playbackCommand
    let command = Task {
      _ = await previous?.result
      try await operation()
    }
    playbackCommand = command
    try await command.value
  }
}
