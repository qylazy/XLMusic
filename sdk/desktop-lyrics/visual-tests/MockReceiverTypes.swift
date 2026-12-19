// Equivalent immutable contract structs matching Receiver.swift for standalone offscreen testing
// when Receiver.swift is not compiled alongside this test target.

struct DesktopSnapshot {
    let title: String
    let artist: String
    let playing: Bool
    let positionMs: Int
    let lines: [DesktopLine]
}

struct DesktopLine {
    let startMs: Int
    let endMs: Int
    let text: String
    let translation: String?
    let words: [DesktopWord]
}

struct DesktopWord {
    let startMs: Int
    let endMs: Int
    let text: String
}
