import Foundation

/// Compile this file and Receiver.swift into the NeteaseLyrics target. The
/// caller supplies a dedicated parent-owned pipe pair after local opt-in.
struct NeteaseDesktopLyricsFrame {
    let title: String
    let artist: String
    let isPlaying: Bool
    let displayedLyricPosition: TimeInterval
    let lyricLines: [LyricLine]
}

/// Call apply for receiver updates and read frame on the original app's
/// presentation clock. Release the adapter on EOF or if permission is revoked.
@MainActor
final class NeteaseDesktopLyricsAdapter {
    private var clock = DesktopLyricsClock()
    private var lines: [LyricLine] = []

    func apply(_ update: DesktopLyricsUpdate) {
        switch update {
        case let .snapshot(snapshot, _):
            lines = snapshot.lines.map { line in
                LyricLine(time: Double(line.startMs) / 1_000, text: line.text,
                    translation: line.translation, wordTimings: line.words.map { word in
                        LyricWordTiming(time: Double(word.startMs) / 1_000,
                            duration: Double(word.endMs - word.startMs) / 1_000, text: word.text)
                    })
            }
        case .clock:
            break
        case .clear:
            lines = []
        }
        clock.apply(update, at: DesktopLyricsClock.nowMs)
    }

    var frame: NeteaseDesktopLyricsFrame? {
        guard let snapshot = clock.snapshot(at: DesktopLyricsClock.nowMs) else { return nil }
        return NeteaseDesktopLyricsFrame(title: snapshot.title, artist: snapshot.artist,
            isPlaying: snapshot.playing, displayedLyricPosition: Double(snapshot.positionMs) / 1_000,
            lyricLines: lines)
    }
}
