import Foundation
import MusicKit

@main
@MainActor
enum AccountMusicTests {
  private struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
  }

  private static func expect(_ condition: Bool, _ message: String) throws {
    if !condition { throw Failure(message) }
  }

  static func main() throws {
    try identifiers()
    try pagination()
    try recommendationKinds()
    try trackIDs()
    try expect(AccountMusic.likesUnavailable.code == "unsupported", "Favorites should report the API limitation")
    print("PASS: Apple Music identifiers, URL rejection, paging, personal mixes and track rows")
  }

  private static func identifiers() throws {
    try expect(try AccountMusicID("p.library") == .unqualified("p.library"), "Library playlist ID changed")
    try expect(try AccountMusicID("i.library") == .unqualified("i.library"), "Library song ID changed")
    try expect(try AccountMusicID("123") == .unqualified("123"), "Existing numeric track IDs lost their fallback")
    for (kind, rawValue): (AccountMusicID.CatalogKind, MusicItemID) in [
      (.playlist, "pl.pm-fixture"), (.song, "123"), (.musicVideo, "456"),
    ] {
      guard let value = AccountMusicID.catalogValue(kind, rawValue) else { throw Failure("Missing catalog ID") }
      try expect(try AccountMusicID(value) == .catalog(kind, rawValue), "Catalog source or media type was lost")
    }
    for value in [
      "", " ", "catalog-song:", "unknown:123", "..", "p.a/b", "p.a?b", "p.a#b", "p.%2f",
      "https://untrusted.invalid/item", "//untrusted.invalid/item", "file:///tmp/item",
      "catalog-playlist:https://untrusted.invalid/item", "catalog-video:12\n34",
    ] {
      do {
        _ = try AccountMusicID(value)
        throw Failure("Accepted a URL or malformed identifier")
      } catch let error as AccountFailure {
        try expect(error.code == "invalid_arguments", "Incorrect malformed identifier error")
      }
    }
  }

  private static func pagination() throws {
    let batches = [["a", "b"], [], ["c"], ["d", "e"]]
    for (offset, ids, hasMore) in [(0, ["a", "b"], true), (2, ["c", "d"], true),
                                  (3, ["d", "e"], false), (4, ["e"], false), (5, [], false)] {
      var result = AccountMusicPage(try AccountPage(["offset": offset, "limit": 2]))
      batchesLoop: for batch in batches {
        for id in batch {
          if result.append(["id": id]) { break batchesLoop }
        }
      }
      let items = result.response["items"] as? [[String: String]]
      try expect(items?.compactMap { $0["id"] } == ids, "Offset or limit did not span batch boundaries")
      try expect(result.response["hasMore"] as? Bool == hasMore, "hasMore requires an actual extra row")
    }
  }

  private static func recommendationKinds() throws {
    for kind in ["personal-mix", "editorial", "external", "replay", "user-shared"] {
      let fixture = """
        {"id":"pl.pm-fixture","type":"playlists","attributes":{
          "name":"Fixture","curatorName":"Fixture curator","playlistType":"\(kind)","isChart":false,
          "url":"https://untrusted.invalid/playlist"}}
        """
      let playlist = try JSONDecoder().decode(Playlist.self, from: Data(fixture.utf8))
      let row = AccountMusic.personalMixRow(playlist)
      if kind == "personal-mix" {
        try expect(row == ["id": "catalog-playlist:pl.pm-fixture", "name": "Fixture", "subtitle": "Fixture curator"],
                   "The playlist should use its catalog ID independently of the response URL")
      } else {
        try expect(row == nil, "Returned a playlist without the personal-mix type")
      }
    }
  }

  private static func trackIDs() throws {
    let song = """
      {"id":"123","type":"songs","attributes":{"name":"Fixture song","artistName":"Fixture artist",
      "albumName":"Fixture album","durationInMillis":205123}}
      """
    let video = """
      {"id":"456","type":"music-videos","attributes":{"name":"Fixture video","artistName":"Fixture artist"}}
      """
    let track = Track.song(try JSONDecoder().decode(Song.self, from: Data(song.utf8)))
    let musicVideo = Track.musicVideo(try JSONDecoder().decode(MusicVideo.self, from: Data(video.utf8)))
    try expect(AccountMusic.trackRow(track, catalog: true)?["id"] == "catalog-song:123", "Missing catalog song type")
    try expect(AccountMusic.trackRow(musicVideo, catalog: true)?["id"] == "catalog-video:456", "Missing catalog video type")
    try expect(AccountMusic.trackRow(track, catalog: false)?["id"] == "123", "Library track response lost compatibility")
    for catalog in [true, false] {
      let item = AccountMusic.trackRow(track, catalog: catalog)
      try expect(item?["album"] == "Fixture album" && item?["durationMs"] == "205123", "Lost title or duration")
      let videoItem = AccountMusic.trackRow(musicVideo, catalog: catalog)
      try expect(videoItem?["album"] == nil && videoItem?["durationMs"] == nil, "Invented missing metadata")
    }
  }
}
