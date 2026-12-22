import Darwin
import Foundation

enum IslandCommand {
    case previous, toggle, next, seek(Int)

    var frame: String {
        switch self {
        case .previous: return #"{"v":1,"type":"control","action":"previous"}"#
        case .toggle: return #"{"v":1,"type":"control","action":"toggle"}"#
        case .next: return #"{"v":1,"type":"control","action":"next"}"#
        case .seek(let ms): return #"{"v":1,"type":"control","action":"seek","positionMs":\#(ms)}"#
        }
    }
}

struct DesktopOptions: Decodable, Equatable, Sendable {
    let desktop, island, locked, info: Bool
    let size, color, opacity: Int
    let alignment: String
    var attachToNotch: Bool? = nil
}

struct DesktopSnapshot: Equatable, Sendable {
    let title: String
    let artist: String
    let playing: Bool
    let positionMs: Int
    let lines: [DesktopLine]
    var appearance: DesktopOptions? = nil
    var cover: String? = nil
    var showWords = true
}

struct DesktopLine: Decodable, Equatable, Sendable {
    let startMs: Int
    let endMs: Int
    let text: String
    let translation: String?
    let words: [DesktopWord]
}

struct DesktopWord: Decodable, Equatable, Sendable {
    let startMs: Int
    let endMs: Int
    let text: String
}

enum DesktopLyricsUpdate: Sendable {
    case snapshot(DesktopSnapshot, durationMs: Int)
    case clock(positionMs: Int, playing: Bool)
    case clear
}

/// Mutate on the presentation owner's executor. Arrival time, never the wall
/// clock, anchors interpolation between the parent's authoritative positions.
struct DesktopLyricsClock {
    private var current: DesktopSnapshot?
    private(set) var durationMs = 0
    private var anchorMs: UInt64 = 0

    static var nowMs: UInt64 { DispatchTime.now().uptimeNanoseconds / 1_000_000 }

    mutating func apply(_ update: DesktopLyricsUpdate, at nowMs: UInt64) {
        switch update {
        case let .snapshot(snapshot, duration):
            current = snapshot
            durationMs = duration
        case let .clock(position, playing):
            if let current {
                self.current = DesktopSnapshot(title: current.title, artist: current.artist,
                    playing: playing, positionMs: position, lines: current.lines,
                    appearance: current.appearance, cover: current.cover, showWords: current.showWords)
            }
        case .clear:
            current = nil
            durationMs = 0
        }
        anchorMs = nowMs
    }

    func snapshot(at nowMs: UInt64) -> DesktopSnapshot? {
        guard let current, current.playing else { return current }
        let elapsed = nowMs >= anchorMs ? min(nowMs - anchorMs, 250) : 0
        let upper = durationMs == 0 ? DesktopLyricsReceiver.maxTime : durationMs
        return DesktopSnapshot(title: current.title, artist: current.artist, playing: true,
            positionMs: min(current.positionMs + Int(elapsed), upper), lines: current.lines,
                    appearance: current.appearance, cover: current.cover, showWords: current.showWords)
    }
}

enum DesktopLyricsReceiverError: Error {
    case invalidFrame, frameTooLarge, invalidSequence, invalidState, idle, io
}

/// Own one invocation per dedicated pair of inherited pipes. The owner calls
/// run off its presentation executor and handles end-of-stream by clearing UI.
/// File descriptor ownership stays with the caller. Callers must handle SIGPIPE
/// or keep the reply read-end open for the lifetime of this invocation.
enum DesktopLyricsReceiver {
    // The AppKit thread and the IPC reader share the same line-delimited pipe.
    private static let outputLock = NSLock()
    static func write(_ line: String, to output: FileHandle) throws {
        outputLock.lock()
        defer { outputLock.unlock() }
        try output.write(contentsOf: Data((line + "\n").utf8))
    }

    static let maxFrame = 4 * 1_024 * 1_024
    static let maxTime = 0x7fff_ffff

    static func hasInheritedPipes() -> Bool {
        [STDIN_FILENO, STDOUT_FILENO].allSatisfy { fd in
            var info = stat()
            return fstat(fd, &info) == 0 && (info.st_mode & S_IFMT) == S_IFIFO
        }
    }

    static func run(input: Int32, output: FileHandle,
                    onUpdate: (DesktopLyricsUpdate) -> Void) throws {
        let decoder = JSONDecoder()
        let reader = FrameReader(input: input)
        var next = 0
        var duration: Int?
        var deadline = DesktopLyricsClock.nowMs + 5_000
        while let frame = try reader.readFrame(before: deadline) {
            guard !frame.contains(0), String(data: frame, encoding: .utf8) != nil else {
                throw DesktopLyricsReceiverError.invalidFrame
            }
            let message = try decoder.decode(Message.self, from: frame)
            guard message.v == 1, message.seq == next else {
                throw DesktopLyricsReceiverError.invalidSequence
            }
            if next == 0 {
                guard message.type == .hello else { throw DesktopLyricsReceiverError.invalidState }
            } else {
                switch message.type {
                case .hello:
                    throw DesktopLyricsReceiverError.invalidState
                case .snapshot:
                    let (snapshot, length) = try message.snapshot()
                    duration = length
                    onUpdate(.snapshot(snapshot, durationMs: length))
                case .clock:
                    guard let duration else { throw DesktopLyricsReceiverError.invalidState }
                    let (position, playing) = try message.clock(duration: duration)
                    onUpdate(.clock(positionMs: position, playing: playing))
                case .clear:
                    duration = nil
                    onUpdate(.clear)
                }
            }
            let reply = next == 0 ? "ready" : "ack"
            try write("{\"v\":1,\"seq\":\(next),\"type\":\"\(reply)\"}", to: output)
            next += 1
            deadline = DesktopLyricsClock.nowMs + 5_000
        }
    }

    private struct Message: Decodable {
        enum Kind: String, Decodable { case hello, snapshot, clock, clear }
        let v: Int
        let seq: Int
        let type: Kind
        let title: String?
        let artist: String?
        let durationMs: Int?
        let positionMs: Int?
        let playing: Bool?
        let lines: [DesktopLine]?
        let appearance: DesktopOptions?
        let cover: String?
        let showWords: Bool?

        func clock(duration: Int) throws -> (Int, Bool) {
            guard let positionMs, let playing,
                  (0 ... (duration == 0 ? maxTime : duration)).contains(positionMs) else {
                throw DesktopLyricsReceiverError.invalidFrame
            }
            return (positionMs, playing)
        }

        func snapshot() throws -> (DesktopSnapshot, Int) {
            guard let title, title.utf8.count <= 1_024,
                  let artist, artist.utf8.count <= 1_024,
                  let durationMs, (0 ... maxTime).contains(durationMs),
                  let lines, lines.count <= 4_096 else {
                throw DesktopLyricsReceiverError.invalidFrame
            }
            let (position, playing) = try clock(duration: durationMs)
            if let a = appearance {
                guard (14...64).contains(a.size), (0...100).contains(a.opacity),
                      (0...0xffffff).contains(a.color), ["left","center","right"].contains(a.alignment)
                else { throw DesktopLyricsReceiverError.invalidFrame }
            }
            var previousStart = 0
            var wordCount = 0
            for line in lines {
                guard line.startMs >= previousStart, line.endMs >= line.startMs,
                      line.endMs <= maxTime, line.words.count <= 512 else {
                    throw DesktopLyricsReceiverError.invalidFrame
                }
                previousStart = line.startMs
                wordCount += line.words.count
                guard wordCount <= 32_768 else { throw DesktopLyricsReceiverError.invalidFrame }
                var previousEnd = line.startMs
                for word in line.words {
                    guard word.startMs >= previousEnd, word.endMs > word.startMs,
                          word.endMs <= line.endMs, !word.text.isEmpty else {
                        throw DesktopLyricsReceiverError.invalidFrame
                    }
                    previousEnd = word.endMs
                }
            }
            return (DesktopSnapshot(title: title, artist: artist, playing: playing,
                positionMs: position, lines: lines, appearance: appearance, cover: cover, showWords: showWords ?? true), durationMs)
        }
    }

    private final class FrameReader {
        let input: Int32
        private var pending = Data()
        private var buffer = [UInt8](repeating: 0, count: 16 * 1_024)

        init(input: Int32) { self.input = input }

        func readFrame(before deadline: UInt64) throws -> Data? {
            var frame = Data()
            while true {
                if let newline = pending.firstIndex(of: 10) {
                    let fragment = pending[..<newline]
                    guard frame.count + fragment.count <= maxFrame else {
                        throw DesktopLyricsReceiverError.frameTooLarge
                    }
                    frame.append(contentsOf: fragment)
                    pending.removeFirst(fragment.count + 1)
                    guard !frame.isEmpty else { throw DesktopLyricsReceiverError.invalidFrame }
                    return frame
                }
                guard frame.count + pending.count <= maxFrame else {
                    throw DesktopLyricsReceiverError.frameTooLarge
                }
                frame.append(pending)
                pending.removeAll(keepingCapacity: true)

                let now = DesktopLyricsClock.nowMs
                guard now < deadline else { throw DesktopLyricsReceiverError.idle }
                var descriptor = pollfd(fd: input, events: Int16(POLLIN), revents: 0)
                let result = poll(&descriptor, 1, Int32(deadline - now))
                if result == 0 { throw DesktopLyricsReceiverError.idle }
                if result < 0 {
                    if errno == EINTR { continue }
                    throw DesktopLyricsReceiverError.io
                }
                let count = buffer.withUnsafeMutableBytes {
                    Darwin.read(input, $0.baseAddress, $0.count)
                }
                if count < 0 {
                    if errno == EINTR { continue }
                    throw DesktopLyricsReceiverError.io
                }
                if count == 0 {
                    if frame.isEmpty { return nil }
                    throw DesktopLyricsReceiverError.invalidFrame
                }
                pending.append(contentsOf: buffer.prefix(count))
            }
        }
    }
}
