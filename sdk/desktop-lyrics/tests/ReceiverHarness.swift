import Darwin
import Foundation

/// Offline executable. It runs the production protocol without AppKit.
@main
enum ReceiverHarness {
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        do {
            if CommandLine.arguments.contains("--clock-test") {
                checkClock()
            } else {
                guard DesktopLyricsReceiver.hasInheritedPipes() else { exit(3) }
                let inspect = CommandLine.arguments.contains("--inspect")
                try DesktopLyricsReceiver.run(input: STDIN_FILENO, output: .standardOutput) { update in
                    guard inspect else { return }
                    switch update {
                    case let .snapshot(snapshot, duration):
                        let line = snapshot.lines.first
                        emit(["snapshot", snapshot.title, snapshot.artist, snapshot.playing,
                              snapshot.positionMs, duration, line?.translation as Any,
                              line?.words.last?.endMs as Any])
                    case let .clock(position, playing):
                        emit(["clock", position, playing])
                    case .clear:
                        emit(["clear"])
                    }
                }
            }
        } catch {
            exit(2)
        }
    }

    static func emit(_ values: [Any]) {
        var data = try! JSONSerialization.data(withJSONObject: values)
        data.append(10)
        try! FileHandle.standardError.write(contentsOf: data)
    }

    static func checkClock() {
        var clock = DesktopLyricsClock()
        let line = DesktopLine(startMs: 500, endMs: 1_000, text: "歌", translation: "song",
            words: [DesktopWord(startMs: 500, endMs: 900, text: "歌")])
        let song = DesktopSnapshot(title: "一", artist: "", playing: true, positionMs: 550, lines: [line])
        clock.apply(.snapshot(song, durationMs: 1_000), at: 100)
        precondition(clock.snapshot(at: 180)?.positionMs == 630)
        precondition(clock.snapshot(at: 9_000)?.positionMs == 800)
        clock.apply(.clock(positionMs: 900, playing: true), at: 1_000)
        precondition(clock.snapshot(at: 1_110)?.positionMs == 1_000)
        clock.apply(.clock(positionMs: 300, playing: false), at: 2_000)
        precondition(clock.snapshot(at: 3_000)?.positionMs == 300)
        precondition(clock.snapshot(at: 3_000)?.lines == [line])
        let next = DesktopSnapshot(title: "二", artist: "", playing: true, positionMs: 0, lines: [])
        clock.apply(.snapshot(next, durationMs: 2_000), at: 4_000)
        precondition(clock.snapshot(at: 4_000) == next)
        clock.apply(.clear, at: 5_000)
        precondition(clock.snapshot(at: 5_000) == nil)
    }
}
