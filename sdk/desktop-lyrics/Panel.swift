import AppKit
import QuartzCore

// MARK: - Appearance & Visual Palette

enum DesktopAppearanceMode: Equatable, Sendable {
    case system
    case light
    case dark
}

struct DesktopLyricsPalette {
    let isDark: Bool
    let capsuleFill: NSColor
    let capsuleTopHighlight: NSColor
    let capsuleBorder: NSColor
    let capsuleShadow: NSColor
    let lyricSung: NSColor
    let lyricSungGlow: NSColor
    let lyricUnsung: NSColor
    let lyricLineOnly: NSColor
    let lyricTextShadow: NSColor
    let translation: NSColor
    let metaText: NSColor
    let accentDot: NSColor
    let pauseBadgeFill: NSColor
    let pauseBadgeStroke: NSColor
    let pauseBadgeGlyph: NSColor
    let gripFill: NSColor
    let gripBorder: NSColor
    let gripBars: NSColor

    /// Airy porcelain-mist daytime palette aligned with XLMusic's lagoon teal accent.
    static let light = DesktopLyricsPalette(
        isDark: false,
        capsuleFill: NSColor(srgbRed: 0.969, green: 0.976, blue: 0.988, alpha: 0.87),
        capsuleTopHighlight: NSColor(srgbRed: 1.000, green: 1.000, blue: 1.000, alpha: 0.92),
        capsuleBorder: NSColor(srgbRed: 0.765, green: 0.827, blue: 0.890, alpha: 0.82),
        capsuleShadow: NSColor(srgbRed: 0.082, green: 0.133, blue: 0.204, alpha: 0.16),
        lyricSung: NSColor(srgbRed: 0.031, green: 0.412, blue: 0.369, alpha: 1.00),
        lyricSungGlow: NSColor(srgbRed: 0.043, green: 0.506, blue: 0.451, alpha: 0.15),
        lyricUnsung: NSColor(srgbRed: 0.094, green: 0.145, blue: 0.212, alpha: 0.44),
        lyricLineOnly: NSColor(srgbRed: 0.082, green: 0.125, blue: 0.184, alpha: 0.97),
        lyricTextShadow: NSColor(srgbRed: 1.000, green: 1.000, blue: 1.000, alpha: 0.74),
        translation: NSColor(srgbRed: 0.255, green: 0.325, blue: 0.416, alpha: 0.93),
        metaText: NSColor(srgbRed: 0.278, green: 0.357, blue: 0.455, alpha: 0.90),
        accentDot: NSColor(srgbRed: 0.043, green: 0.506, blue: 0.451, alpha: 0.88),
        pauseBadgeFill: NSColor(srgbRed: 0.043, green: 0.506, blue: 0.451, alpha: 0.11),
        pauseBadgeStroke: NSColor(srgbRed: 0.043, green: 0.506, blue: 0.451, alpha: 0.30),
        pauseBadgeGlyph: NSColor(srgbRed: 0.031, green: 0.412, blue: 0.369, alpha: 0.94),
        gripFill: NSColor(srgbRed: 0.949, green: 0.969, blue: 0.988, alpha: 0.94),
        gripBorder: NSColor(srgbRed: 0.749, green: 0.820, blue: 0.890, alpha: 0.86),
        gripBars: NSColor(srgbRed: 0.337, green: 0.420, blue: 0.518, alpha: 0.88)
    )

    /// Calm twilight-slate nighttime palette aligned with XLMusic's seafoam glow accent.
    static let dark = DesktopLyricsPalette(
        isDark: true,
        capsuleFill: NSColor(srgbRed: 0.071, green: 0.090, blue: 0.125, alpha: 0.84),
        capsuleTopHighlight: NSColor(srgbRed: 0.929, green: 0.953, blue: 0.976, alpha: 0.16),
        capsuleBorder: NSColor(srgbRed: 0.235, green: 0.302, blue: 0.400, alpha: 0.68),
        capsuleShadow: NSColor(srgbRed: 0.012, green: 0.024, blue: 0.047, alpha: 0.52),
        lyricSung: NSColor(srgbRed: 0.380, green: 0.918, blue: 0.835, alpha: 1.00),
        lyricSungGlow: NSColor(srgbRed: 0.298, green: 0.831, blue: 0.745, alpha: 0.28),
        lyricUnsung: NSColor(srgbRed: 0.929, green: 0.953, blue: 0.976, alpha: 0.46),
        lyricLineOnly: NSColor(srgbRed: 0.945, green: 0.969, blue: 0.988, alpha: 0.98),
        lyricTextShadow: NSColor(srgbRed: 0.016, green: 0.031, blue: 0.063, alpha: 0.74),
        translation: NSColor(srgbRed: 0.675, green: 0.745, blue: 0.835, alpha: 0.93),
        metaText: NSColor(srgbRed: 0.718, green: 0.788, blue: 0.871, alpha: 0.90),
        accentDot: NSColor(srgbRed: 0.298, green: 0.831, blue: 0.745, alpha: 0.90),
        pauseBadgeFill: NSColor(srgbRed: 0.298, green: 0.831, blue: 0.745, alpha: 0.14),
        pauseBadgeStroke: NSColor(srgbRed: 0.298, green: 0.831, blue: 0.745, alpha: 0.35),
        pauseBadgeGlyph: NSColor(srgbRed: 0.380, green: 0.918, blue: 0.835, alpha: 0.96),
        gripFill: NSColor(srgbRed: 0.125, green: 0.161, blue: 0.216, alpha: 0.95),
        gripBorder: NSColor(srgbRed: 0.263, green: 0.333, blue: 0.439, alpha: 0.80),
        gripBars: NSColor(srgbRed: 0.620, green: 0.710, blue: 0.820, alpha: 0.90)
    )

    static func resolve(mode: DesktopAppearanceMode, effectiveAppearance: NSAppearance?) -> DesktopLyricsPalette {
        switch mode {
        case .light:
            return .light
        case .dark:
            return .dark
        case .system:
            let match = effectiveAppearance?.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua ? .dark : .light
        }
    }
}

// MARK: - Normalized Internal Models & Pure Engine

struct NormalizedWord: Equatable {
    let startMs: Int
    let endMs: Int
    let text: String
    let utf16Location: Int
    let utf16Length: Int
}

struct NormalizedLine: Equatable {
    let index: Int
    let startMs: Int
    let endMs: Int
    let hasExplicitEnd: Bool
    let text: String
    let translation: String?
    let words: [NormalizedWord]

    var hasWordTiming: Bool { !words.isEmpty }
}

enum DesktopContentStage: Equatable {
    case hidden
    case intro(title: String, artist: String)
    case lyric(lineIndex: Int)
    case interlude(title: String, artist: String, nextLineIndex: Int?)
}

enum DesktopRefreshTier: Equatable {
    /// Timer completely stopped (0 Hz): hidden, paused with settled transitions, or outro complete.
    case stopped
    /// High-smoothness sweep or line transition (60 Hz normal, 30 Hz Low Power Mode).
    case activeSweep
    /// Low-power boundary monitoring (12 Hz): line-only lyrics, word gap, intro/interlude, or Reduce Motion.
    case lineHold

    func interval(lowPowerMode: Bool) -> TimeInterval? {
        switch self {
        case .stopped:
            return nil
        case .activeSweep:
            return lowPowerMode ? (1.0 / 30.0) : (1.0 / 60.0)
        case .lineHold:
            return lowPowerMode ? (1.0 / 8.0) : (1.0 / 12.0)
        }
    }
}

struct DesktopRenderFrame: Equatable {
    let stage: DesktopContentStage
    let activeLine: NormalizedLine?
    let activeWordProgresses: [Double]
    let outgoingLine: NormalizedLine?
    let outgoingWordProgresses: [Double]
    let transitionProgress: Double
    let isPlaying: Bool
    let isPaused: Bool
    let reducedMotion: Bool
    let positionMs: Double
    let interludePhase: Double
}

struct DesktopInteractionState: Equatable {
    let isHoveringPanel: Bool
    let showGripPill: Bool
    let isDragReady: Bool
    let ignoresMouseEvents: Bool
}

/// Pure, deterministic timing, line-switching, word-sweep, and adaptive-refresh state machine.
final class DesktopLyricsEngine {
    static let jitterSnapThresholdMs: Double = 55.0
    static let jitterDampeningFactor: Double = 0.22
    static let extrapolationHorizonMs: Double = 260.0
    static let lineTransitionDurationSec: Double = 0.26
    static let interludeLeadGapMs: Double = 1300.0
    static let interludeTailGapMs: Double = 1100.0
    static let outroHoldMs: Double = 3200.0
    static let sweepLeadInMs: Double = 85.0

    private(set) var title: String = ""
    private(set) var artist: String = ""
    private(set) var lines: [NormalizedLine] = []
    private(set) var isPlaying: Bool = false
    private(set) var reducedMotion: Bool = false

    private(set) var renderedMs: Double = 0
    private var anchorClockSec: Double = 0
    private var anchorPositionMs: Double = 0
    private var hasReceivedSnapshot: Bool = false
    private var trackMaxMs: Double = 0

    private(set) var activeStage: DesktopContentStage = .hidden
    private var outgoingLine: NormalizedLine?
    private var outgoingWordProgresses: [Double] = []
    private var transitionStartSec: Double = 0
    private(set) var transitionProgress: Double = 1.0
    private var interludePhaseOriginSec: Double = 0

    // MARK: Snapshot Comparison (without extending Sol's structs)

    static func normalizeLines(_ rawLines: [DesktopLine]) -> [NormalizedLine] {
        var filtered: [(origIdx: Int, line: DesktopLine, text: String, translation: String?)] = []
        filtered.reserveCapacity(rawLines.count)

        for (idx, line) in rawLines.enumerated() {
            let trimmedText = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawTranslation = line.translation?.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanTranslation = (rawTranslation?.isEmpty == false) ? rawTranslation : nil
            if trimmedText.isEmpty && cleanTranslation == nil {
                continue
            }
            filtered.append((idx, line, line.text, cleanTranslation))
        }

        // Preserve relative order on identical timestamps while guaranteeing binary-search order.
        let sorted = filtered.sorted { lhs, rhs in
            if lhs.line.startMs != rhs.line.startMs {
                return lhs.line.startMs < rhs.line.startMs
            }
            return lhs.origIdx < rhs.origIdx
        }

        var result: [NormalizedLine] = []
        result.reserveCapacity(sorted.count)

        for (index, item) in sorted.enumerated() {
            let startMs = max(0, item.line.startMs)
            let hasExplicitEnd = item.line.endMs > startMs
            let inferredEndMs: Int
            if hasExplicitEnd {
                inferredEndMs = item.line.endMs
            } else if index + 1 < sorted.count {
                inferredEndMs = max(startMs, sorted[index + 1].line.startMs)
            } else {
                inferredEndMs = startMs + 5000
            }

            let validatedWords = validateWords(
                item.line.words,
                lineText: item.text,
                lineStartMs: startMs,
                lineEndMs: inferredEndMs
            )

            result.append(
                NormalizedLine(
                    index: index,
                    startMs: startMs,
                    endMs: inferredEndMs,
                    hasExplicitEnd: hasExplicitEnd,
                    text: item.text,
                    translation: item.translation,
                    words: validatedWords
                )
            )
        }
        return result
    }

    /// Strictly validates real word timings; returns empty array to fall back to clean line-level display
    /// whenever words are absent, misaligned with line text, non-monotonic, or a single line-wide stub.
    static func validateWords(
        _ rawWords: [DesktopWord],
        lineText: String,
        lineStartMs: Int,
        lineEndMs: Int
    ) -> [NormalizedWord] {
        guard !rawWords.isEmpty, !lineText.isEmpty else { return [] }

        var joined = ""
        joined.reserveCapacity(lineText.count)
        var prevStart = Int.min
        var hasPositiveDuration = false

        var normalized: [NormalizedWord] = []
        normalized.reserveCapacity(rawWords.count)
        var utf16Offset = 0

        for word in rawWords {
            if word.endMs < word.startMs || word.startMs < prevStart {
                return []
            }
            if word.endMs > word.startMs {
                hasPositiveDuration = true
            }
            prevStart = word.startMs
            joined.append(word.text)

            let length = (word.text as NSString).length
            normalized.append(
                NormalizedWord(
                    startMs: word.startMs,
                    endMs: word.endMs,
                    text: word.text,
                    utf16Location: utf16Offset,
                    utf16Length: length
                )
            )
            utf16Offset += length
        }

        guard hasPositiveDuration, joined == lineText else {
            return []
        }

        // A single segment covering a multi-character sentence lacks real word boundaries: keep line-level.
        if normalized.count == 1,
           normalized[0].startMs == lineStartMs,
           normalized[0].endMs == lineEndMs,
           lineText.count > 6 {
            return []
        }

        return normalized
    }

    // MARK: Update & Clock Control

    func setReducedMotion(_ reduced: Bool, nowSec: Double) {
        guard reducedMotion != reduced else { return }
        reducedMotion = reduced
        if reduced {
            transitionProgress = 1.0
            outgoingLine = nil
            outgoingWordProgresses = []
        }
        reanchorClock(toMs: renderedMs, nowSec: nowSec)
    }

    /// Ingests a new immutable snapshot from Receiver and updates track/clock/line state.
    /// Returns `true` if track identity changed.
    @discardableResult
    func apply(_ snapshot: DesktopSnapshot, nowSec: Double) -> Bool {
        let newTitle = snapshot.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let newArtist = snapshot.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let newLines = Self.normalizeLines(snapshot.lines)

        let isTrackChange = !hasReceivedSnapshot
            || newTitle != title
            || newArtist != artist
            || newLines != lines

        let targetMs = max(0.0, Double(snapshot.positionMs))
        let wasPlaying = isPlaying

        if isTrackChange {
            hasReceivedSnapshot = true
            title = newTitle
            artist = newArtist
            lines = newLines
            isPlaying = snapshot.playing
            trackMaxMs = Self.computeTrackMaxMs(for: newLines)

            // Immediate alignment on track change: no stale carry-over or transition ghost.
            renderedMs = targetMs
            reanchorClock(toMs: targetMs, nowSec: nowSec)
            outgoingLine = nil
            outgoingWordProgresses = []
            transitionProgress = 1.0
            interludePhaseOriginSec = nowSec
            activeStage = resolveStage(atMs: renderedMs)
            return true
        }

        // Same track: update playing state and converge or snap clock.
        let elapsedSinceAnchorMs = max(0.0, (nowSec - anchorClockSec) * 1000.0)
        let wasStalledAtHorizon = elapsedSinceAnchorMs >= Self.extrapolationHorizonMs
        if wasPlaying && !reducedMotion {
            advanceClockOnly(to: nowSec)
        }

        isPlaying = snapshot.playing
        let delta = targetMs - renderedMs
        let isSeek = abs(delta) > Self.jitterSnapThresholdMs

        if !isPlaying || reducedMotion || !wasPlaying || isSeek || wasStalledAtHorizon {
            renderedMs = targetMs
            reanchorClock(toMs: targetMs, nowSec: nowSec)
        } else {
            renderedMs += delta * Self.jitterDampeningFactor
            reanchorClock(toMs: renderedMs, nowSec: nowSec)
        }

        updateStage(nowSec: nowSec, allowTransition: isPlaying && !isSeek && !reducedMotion)
        return false
    }

    /// Advances internal playback clock & line transition to monotonic `nowSec`.
    func tick(nowSec: Double) {
        if isPlaying && !lines.isEmpty {
            advanceClockOnly(to: nowSec)
            updateStage(nowSec: nowSec, allowTransition: !reducedMotion)
        }

        if transitionProgress < 1.0 {
            if reducedMotion {
                transitionProgress = 1.0
                outgoingLine = nil
                outgoingWordProgresses = []
            } else {
                let elapsed = max(0, nowSec - transitionStartSec)
                let progress = min(1.0, elapsed / Self.lineTransitionDurationSec)
                transitionProgress = progress
                if progress >= 1.0 {
                    outgoingLine = nil
                    outgoingWordProgresses = []
                }
            }
        }
    }

    func reset() {
        title = ""
        artist = ""
        lines = []
        isPlaying = false
        renderedMs = 0
        anchorClockSec = 0
        anchorPositionMs = 0
        hasReceivedSnapshot = false
        trackMaxMs = 0
        activeStage = .hidden
        outgoingLine = nil
        outgoingWordProgresses = []
        transitionProgress = 1.0
    }

    // MARK: Render Frame & Adaptive Refresh Tier

    func renderFrame(nowSec: Double) -> DesktopRenderFrame {
        let activeLine: NormalizedLine?
        let activeProgresses: [Double]

        switch activeStage {
        case .lyric(let idx) where idx >= 0 && idx < lines.count:
            let line = lines[idx]
            activeLine = line
            activeProgresses = Self.wordProgresses(
                for: line,
                atMs: renderedMs,
                reducedMotion: reducedMotion
            )
        default:
            activeLine = nil
            activeProgresses = []
        }

        let phase: Double
        if isPlaying && !reducedMotion {
            phase = max(0, nowSec - interludePhaseOriginSec)
        } else {
            phase = 0
        }

        return DesktopRenderFrame(
            stage: activeStage,
            activeLine: activeLine,
            activeWordProgresses: activeProgresses,
            outgoingLine: transitionProgress < 1.0 ? outgoingLine : nil,
            outgoingWordProgresses: transitionProgress < 1.0 ? outgoingWordProgresses : [],
            transitionProgress: transitionProgress,
            isPlaying: isPlaying,
            isPaused: !isPlaying && activeStage != .hidden,
            reducedMotion: reducedMotion,
            positionMs: renderedMs,
            interludePhase: phase
        )
    }

    func recommendedRefreshTier() -> DesktopRefreshTier {
        if lines.isEmpty {
            return .stopped
        }

        // Finish an in-flight transition smoothly even if playback just paused.
        if transitionProgress < 1.0 && !reducedMotion {
            return .activeSweep
        }

        guard isPlaying else {
            return .stopped
        }

        // Once completely past the track's outro window, stop ticking to keep idle CPU at 0%.
        if activeStage == .hidden && renderedMs >= trackMaxMs {
            return .stopped
        }

        // If host stopped sending clock heartbeats and we reached the short interpolation horizon,
        // pause ticking until the next authoritative snapshot arrives (zero runaway CPU on buffer stall).
        if (renderedMs - anchorPositionMs) >= Self.extrapolationHorizonMs - 0.5 {
            return .stopped
        }

        if reducedMotion {
            return .lineHold
        }

        switch activeStage {
        case .lyric(let idx):
            guard idx >= 0 && idx < lines.count else {
                return .lineHold
            }
            let line = lines[idx]
            guard line.hasWordTiming else {
                return .lineHold
            }
            // High refresh rate only when actively sweeping inside a word or just entering one.
            for word in line.words {
                let start = Double(word.startMs) - Self.sweepLeadInMs
                let end = Double(word.endMs) + 32.0
                if renderedMs >= start && renderedMs <= end {
                    return .activeSweep
                }
            }
            return .lineHold

        case .intro, .interlude:
            return .lineHold

        case .hidden:
            // Waiting for first line when title is empty, or finished outro.
            return renderedMs < trackMaxMs ? .lineHold : .stopped
        }
    }

    // MARK: Word Progress & Stage Resolution

    static func wordProgresses(
        for line: NormalizedLine,
        atMs nowMs: Double,
        reducedMotion: Bool
    ) -> [Double] {
        guard line.hasWordTiming else { return [] }
        return line.words.map { word in
            let start = Double(word.startMs)
            let end = Double(word.endMs)
            if nowMs < start {
                return 0.0
            }
            if reducedMotion || end <= start || nowMs >= end {
                return 1.0
            }
            return min(1.0, max(0.0, (nowMs - start) / (end - start)))
        }
    }

    static func activeLineIndex(in lines: [NormalizedLine], atMs nowMs: Double) -> Int? {
        guard !lines.isEmpty else { return nil }
        if nowMs < Double(lines[0].startMs) {
            return nil
        }
        var lo = 0
        var hi = lines.count - 1
        var answer = 0
        while lo <= hi {
            let mid = (lo + hi) >> 1
            if Double(lines[mid].startMs) <= nowMs {
                answer = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return answer
    }

    // MARK: Private Helpers

    private static func computeTrackMaxMs(for lines: [NormalizedLine]) -> Double {
        guard let last = lines.last else { return 0 }
        let lastWordEnd = last.words.map(\.endMs).max() ?? 0
        let lastEnd = max(last.endMs, lastWordEnd, last.startMs + 5000)
        return Double(lastEnd) + outroHoldMs
    }

    private func reanchorClock(toMs ms: Double, nowSec: Double) {
        anchorPositionMs = ms
        anchorClockSec = nowSec
    }

    private func advanceClockOnly(to nowSec: Double) {
        let elapsedMs = min(max(0.0, (nowSec - anchorClockSec) * 1000.0), Self.extrapolationHorizonMs)
        let projected = anchorPositionMs + elapsedMs
        renderedMs = min(projected, trackMaxMs + 100.0)
    }

    private func resolveStage(atMs nowMs: Double) -> DesktopContentStage {
        guard !lines.isEmpty else {
            return .hidden
        }

        guard let index = Self.activeLineIndex(in: lines, atMs: nowMs) else {
            // Before the first vocal line (intro).
            if !title.isEmpty || !artist.isEmpty {
                return .intro(title: title, artist: artist)
            }
            return .hidden
        }

        let current = lines[index]
        let isLastLine = (index == lines.count - 1)
        let currentEffectiveEnd = Double(max(current.endMs, current.words.map(\.endMs).max() ?? current.endMs))

        if isLastLine {
            if nowMs > currentEffectiveEnd + Self.outroHoldMs {
                return .hidden
            }
            return .lyric(lineIndex: index)
        }

        let next = lines[index + 1]
        if current.hasExplicitEnd
            && nowMs > currentEffectiveEnd + Self.interludeTailGapMs
            && Double(next.startMs) - nowMs > Self.interludeLeadGapMs {
            return .interlude(title: title, artist: artist, nextLineIndex: index + 1)
        }

        return .lyric(lineIndex: index)
    }

    private func updateStage(nowSec: Double, allowTransition: Bool) {
        let previousStage = activeStage
        let nextStage = resolveStage(atMs: renderedMs)
        guard previousStage != nextStage else { return }

        if allowTransition,
           case .lyric(let prevIdx) = previousStage,
           case .lyric(let nextIdx) = nextStage,
           prevIdx >= 0, prevIdx < lines.count,
           nextIdx != prevIdx {
            let prevLine = lines[prevIdx]
            outgoingLine = prevLine
            outgoingWordProgresses = Self.wordProgresses(
                for: prevLine,
                atMs: Double(max(prevLine.endMs, prevLine.words.map(\.endMs).max() ?? prevLine.endMs)),
                reducedMotion: reducedMotion
            )
            transitionStartSec = nowSec
            transitionProgress = 0.0
        } else {
            outgoingLine = nil
            outgoingWordProgresses = []
            transitionProgress = 1.0
        }

        if case .intro = nextStage {
            interludePhaseOriginSec = nowSec
        } else if case .interlude = nextStage {
            interludePhaseOriginSec = nowSec
        }

        activeStage = nextStage
    }
}

// MARK: - Interaction & Screen Geometry Helpers

enum DesktopPanelGeometry {
    static let defaultWidth: CGFloat = 760
    static let defaultHeight: CGFloat = 158
    static let bottomMargin: CGFloat = 68
    static let screenEdgeInset: CGFloat = 12
    static let gripSlotHeight: CGFloat = 24
    static let gripSize = CGSize(width: 72, height: 18)

    static func defaultOrigin(for panelSize: CGSize, visibleFrame: CGRect) -> CGPoint {
        let x = visibleFrame.midX - panelSize.width * 0.5
        let y = visibleFrame.minY + bottomMargin
        return clampOrigin(CGPoint(x: x, y: y), panelSize: panelSize, visibleFrames: [visibleFrame])
    }

    static func clampOrigin(
        _ origin: CGPoint,
        panelSize: CGSize,
        visibleFrames: [CGRect]
    ) -> CGPoint {
        guard !visibleFrames.isEmpty else { return origin }

        let targetCenter = CGPoint(
            x: origin.x + panelSize.width * 0.5,
            y: origin.y + panelSize.height * 0.5
        )

        let bestScreen = visibleFrames.min { a, b in
            distanceSquared(from: targetCenter, to: a) < distanceSquared(from: targetCenter, to: b)
        } ?? visibleFrames[0]

        let inset = screenEdgeInset
        let minX = bestScreen.minX + inset
        let maxX = max(minX, bestScreen.maxX - panelSize.width - inset)
        let minY = bestScreen.minY + inset
        let maxY = max(minY, bestScreen.maxY - panelSize.height - inset)

        return CGPoint(
            x: min(max(origin.x, minX), maxX),
            y: min(max(origin.y, minY), maxY)
        )
    }

    static func evaluateInteraction(
        mouseInView: CGPoint?,
        optionKeyDown: Bool,
        isDragging: Bool,
        gripRect: CGRect,
        capsuleRect: CGRect
    ) -> DesktopInteractionState {
        if isDragging {
            return DesktopInteractionState(
                isHoveringPanel: true,
                showGripPill: true,
                isDragReady: true,
                ignoresMouseEvents: false
            )
        }

        guard let point = mouseInView else {
            return DesktopInteractionState(
                isHoveringPanel: false,
                showGripPill: false,
                isDragReady: false,
                ignoresMouseEvents: true
            )
        }

        let expandedGrip = gripRect.insetBy(dx: -8, dy: -6)
        let hoverZone = capsuleRect.union(expandedGrip).insetBy(dx: -8, dy: -6)

        let inGrip = expandedGrip.contains(point)
        let inHoverZone = hoverZone.contains(point)
        let dragReady = inGrip || (optionKeyDown && inHoverZone)

        return DesktopInteractionState(
            isHoveringPanel: inHoverZone,
            showGripPill: inHoverZone,
            isDragReady: dragReady,
            ignoresMouseEvents: !dragReady
        )
    }

    private static func distanceSquared(from p: CGPoint, to rect: CGRect) -> CGFloat {
        let cx = min(max(p.x, rect.minX), rect.maxX)
        let cy = min(max(p.y, rect.minY), rect.maxY)
        let dx = p.x - cx
        let dy = p.y - cy
        return dx * dx + dy * dy
    }
}

// MARK: - Single-Shaping TextKit Measurement Cache

struct MeasuredLyricLine {
    let textStorage: NSTextStorage
    let layoutManager: NSLayoutManager
    let textContainer: NSTextContainer
    let primaryUsedRect: CGRect
    let wordBoxes: [[CGRect]]
    let translationStorage: NSTextStorage?
    let translationLayoutManager: NSLayoutManager?
    let translationContainer: NSTextContainer?
    let translationUsedRect: CGRect
    let contentSize: CGSize
}

@MainActor
final class LyricLayoutCache {
    private struct CacheKey: Hashable {
        let text: String
        let translation: String?
        let wordRanges: [Int]
        let maxWidthBucket: Int
    }

    private var entries: [CacheKey: MeasuredLyricLine] = [:]
    private var lruOrder: [CacheKey] = []
    private let maxEntries = 24

    static let primaryFont = NSFont.systemFont(ofSize: 24, weight: .semibold)
    static let translationFont = NSFont.systemFont(ofSize: 13.5, weight: .medium)
    static let metaTitleFont = NSFont.systemFont(ofSize: 15.5, weight: .semibold)
    static let metaArtistFont = NSFont.systemFont(ofSize: 13.5, weight: .medium)
    static let translationGap: CGFloat = 5.0

    func measure(line: NormalizedLine, maxTextWidth: CGFloat) -> MeasuredLyricLine {
        let widthBucket = Int(maxTextWidth.rounded())
        let key = CacheKey(
            text: line.text,
            translation: line.translation,
            wordRanges: line.words.flatMap { [$0.utf16Location, $0.utf16Length] },
            maxWidthBucket: widthBucket
        )

        if let cached = entries[key] {
            return cached
        }

        let measured = buildMeasurement(line: line, maxTextWidth: CGFloat(widthBucket))
        entries[key] = measured
        lruOrder.append(key)
        if lruOrder.count > maxEntries {
            let evicted = lruOrder.removeFirst()
            entries.removeValue(forKey: evicted)
        }
        return measured
    }

    func clear() {
        entries.removeAll()
        lruOrder.removeAll()
    }

    private func buildMeasurement(line: NormalizedLine, maxTextWidth: CGFloat) -> MeasuredLyricLine {
        let primaryParagraph = NSMutableParagraphStyle()
        primaryParagraph.alignment = .center
        primaryParagraph.lineBreakMode = .byWordWrapping
        primaryParagraph.lineSpacing = 3.0

        let primaryAttributes: [NSAttributedString.Key: Any] = [
            .font: Self.primaryFont,
            .paragraphStyle: primaryParagraph,
            .kern: -0.25,
        ]

        let storage = NSTextStorage(string: line.text, attributes: primaryAttributes)
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: maxTextWidth, height: 120))
        container.lineFragmentPadding = 0
        container.maximumNumberOfLines = 2
        container.lineBreakMode = .byTruncatingTail

        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        layoutManager.ensureLayout(for: container)

        let usedRect = layoutManager.usedRect(for: container)

        var wordBoxes: [[CGRect]] = []
        wordBoxes.reserveCapacity(line.words.count)
        let fullLength = storage.length

        for word in line.words {
            let clampedLoc = min(max(0, word.utf16Location), fullLength)
            let clampedLen = min(max(0, word.utf16Length), fullLength - clampedLoc)
            guard clampedLen > 0 else {
                wordBoxes.append([])
                continue
            }
            let charRange = NSRange(location: clampedLoc, length: clampedLen)
            let glyphRange = layoutManager.glyphRange(forCharacterRange: charRange, actualCharacterRange: nil)
            var rects: [CGRect] = []
            layoutManager.enumerateEnclosingRects(
                forGlyphRange: glyphRange,
                withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                in: container
            ) { rect, _ in
                if rect.width > 0.01 && rect.height > 0.01 {
                    rects.append(rect)
                }
            }
            wordBoxes.append(rects)
        }

        // Optional translation layout
        var transStorage: NSTextStorage?
        var transLayoutManager: NSLayoutManager?
        var transContainer: NSTextContainer?
        var transUsedRect: CGRect = .zero

        if let translation = line.translation, !translation.isEmpty {
            let transParagraph = NSMutableParagraphStyle()
            transParagraph.alignment = .center
            transParagraph.lineBreakMode = .byWordWrapping
            transParagraph.lineSpacing = 2.0

            let transAttrs: [NSAttributedString.Key: Any] = [
                .font: Self.translationFont,
                .paragraphStyle: transParagraph,
                .kern: -0.1,
            ]
            let ts = NSTextStorage(string: translation, attributes: transAttrs)
            let tlm = NSLayoutManager()
            let tc = NSTextContainer(size: CGSize(width: maxTextWidth, height: 48))
            tc.lineFragmentPadding = 0
            tc.maximumNumberOfLines = 2
            tc.lineBreakMode = .byTruncatingTail

            tlm.addTextContainer(tc)
            ts.addLayoutManager(tlm)
            tlm.ensureLayout(for: tc)

            transStorage = ts
            transLayoutManager = tlm
            transContainer = tc
            transUsedRect = tlm.usedRect(for: tc)
        }

        let contentWidth = max(usedRect.width, transUsedRect.width)
        let contentHeight: CGFloat
        if transUsedRect.height > 0 {
            contentHeight = usedRect.height + Self.translationGap + transUsedRect.height
        } else {
            contentHeight = usedRect.height
        }

        return MeasuredLyricLine(
            textStorage: storage,
            layoutManager: layoutManager,
            textContainer: container,
            primaryUsedRect: usedRect,
            wordBoxes: wordBoxes,
            translationStorage: transStorage,
            translationLayoutManager: transLayoutManager,
            translationContainer: transContainer,
            translationUsedRect: transUsedRect,
            contentSize: CGSize(width: ceil(contentWidth), height: ceil(contentHeight))
        )
    }
}

// MARK: - Floating Non-Activating NSPanel

final class FloatingLyricsWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(contentRect: CGRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isMovableByWindowBackground = false
        collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle,
        ]
        animationBehavior = .none
    }
}

// MARK: - Pure CoreGraphics + AppKit Canvas View (Live & Offscreen)

@MainActor
final class DesktopLyricsCanvasView: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    var appearanceMode: DesktopAppearanceMode = .system {
        didSet {
            if appearanceMode != oldValue {
                needsDisplay = true
            }
        }
    }

    var onCapsuleGeometryChanged: ((CGRect, CGRect) -> Void)?
    var onDragBegan: (() -> Void)?
    var onDragDelta: ((CGSize) -> Void)?
    var onDragEnded: (() -> Void)?
    var onResetPositionRequested: (() -> Void)?

    private let layoutCache = LyricLayoutCache()
    private var frameState = DesktopRenderFrame(
        stage: .hidden,
        activeLine: nil,
        activeWordProgresses: [],
        outgoingLine: nil,
        outgoingWordProgresses: [],
        transitionProgress: 1.0,
        isPlaying: false,
        isPaused: false,
        reducedMotion: false,
        positionMs: 0,
        interludePhase: 0
    )
    private var interactionState = DesktopInteractionState(
        isHoveringPanel: false,
        showGripPill: false,
        isDragReady: false,
        ignoresMouseEvents: true
    )

    private(set) var currentCapsuleRect: CGRect = .zero
    private(set) var currentGripRect: CGRect = .zero
    private var lastDragScreenLocation: CGPoint?
    private var smoothedCapsuleSize: CGSize = .zero

    private struct RenderSignature: Equatable {
        let stage: DesktopContentStage
        let activeLineIndex: Int?
        let activeText: String?
        let quantizedProgresses: [Int]
        let outgoingIndex: Int?
        let transitionBucket: Int
        let isPaused: Bool
        let reducedMotion: Bool
        let showGrip: Bool
        let isDragReady: Bool
        let interludeBucket: Int
        let isDark: Bool
    }

    private var lastSignature: RenderSignature?

    func clearCaches() {
        layoutCache.clear()
        smoothedCapsuleSize = .zero
        lastSignature = nil
    }

    func update(frame: DesktopRenderFrame, interaction: DesktopInteractionState, force: Bool = false) {
        frameState = frame
        interactionState = interaction

        let palette = DesktopLyricsPalette.resolve(mode: appearanceMode, effectiveAppearance: effectiveAppearance)
        let signature = RenderSignature(
            stage: frame.stage,
            activeLineIndex: frame.activeLine?.index,
            activeText: frame.activeLine?.text,
            quantizedProgresses: frame.activeWordProgresses.map { Int(($0 * 1000.0).rounded()) },
            outgoingIndex: frame.outgoingLine?.index,
            transitionBucket: Int((frame.transitionProgress * 200.0).rounded()),
            isPaused: frame.isPaused,
            reducedMotion: frame.reducedMotion,
            showGrip: interaction.showGripPill,
            isDragReady: interaction.isDragReady,
            interludeBucket: Int((frame.interludePhase * 12.0).rounded()),
            isDark: palette.isDark
        )

        if force || signature != lastSignature {
            lastSignature = signature
            updateCapsuleGeometry()
            needsDisplay = true
        }
    }

    // MARK: Drag Handling

    override func mouseDown(with event: NSEvent) {
        let localPoint = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2 && currentGripRect.insetBy(dx: -8, dy: -6).contains(localPoint) {
            onResetPositionRequested?()
            return
        }
        guard interactionState.isDragReady else { return }
        lastDragScreenLocation = NSEvent.mouseLocation
        NSCursor.closedHand.set()
        onDragBegan?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let previous = lastDragScreenLocation else { return }
        let current = NSEvent.mouseLocation
        let delta = CGSize(width: current.x - previous.x, height: current.y - previous.y)
        lastDragScreenLocation = current
        onDragDelta?(delta)
    }

    override func mouseUp(with event: NSEvent) {
        guard lastDragScreenLocation != nil else { return }
        lastDragScreenLocation = nil
        NSCursor.arrow.set()
        onDragEnded?()
    }

    // MARK: Geometry Calculation

    private var maxTextWidth: CGFloat {
        max(220, bounds.width - 104)
    }

    private func computeTargetCapsuleSize(for frame: DesktopRenderFrame) -> CGSize {
        switch frame.stage {
        case .hidden:
            return .zero

        case .intro(let title, let artist), .interlude(let title, let artist, _):
            let header = formatMetaHeader(title: title, artist: artist)
            let attrs: [NSAttributedString.Key: Any] = [.font: LyricLayoutCache.metaTitleFont]
            let textWidth = header.isEmpty ? 0 : ceil((header as NSString).size(withAttributes: attrs).width)
            let dotsWidth: CGFloat = 34
            let spacing: CGFloat = header.isEmpty ? 0 : 12
            let pauseExtra: CGFloat = frame.isPaused ? 28 : 0
            let totalWidth = min(bounds.width - 48, max(126, textWidth + dotsWidth + spacing + pauseExtra + 46))
            return CGSize(width: totalWidth, height: 46)

        case .lyric:
            guard let activeLine = frame.activeLine else { return .zero }
            let activeMeasured = layoutCache.measure(line: activeLine, maxTextWidth: maxTextWidth)
            let pauseExtra: CGFloat = frame.isPaused ? 26 : 0
            let horizontalPadding: CGFloat = 54 + pauseExtra
            let verticalPadding: CGFloat = activeLine.translation != nil ? 26 : 24

            let targetWidth = min(bounds.width - 36, max(172, activeMeasured.contentSize.width + horizontalPadding))
            let targetHeight = min(bounds.height - DesktopPanelGeometry.gripSlotHeight - 24, max(54, activeMeasured.contentSize.height + verticalPadding))

            if let outgoing = frame.outgoingLine, frame.transitionProgress < 1.0, !frame.reducedMotion {
                let outMeasured = layoutCache.measure(line: outgoing, maxTextWidth: maxTextWidth)
                let outVPadding: CGFloat = outgoing.translation != nil ? 26 : 24
                let outWidth = min(bounds.width - 36, max(172, outMeasured.contentSize.width + horizontalPadding))
                let outHeight = min(bounds.height - DesktopPanelGeometry.gripSlotHeight - 24, max(54, outMeasured.contentSize.height + outVPadding))
                let eased = easeOutCubic(frame.transitionProgress)
                return CGSize(
                    width: outWidth + (targetWidth - outWidth) * eased,
                    height: outHeight + (targetHeight - outHeight) * eased
                )
            }
            return CGSize(width: targetWidth, height: targetHeight)
        }
    }

    private func updateCapsuleGeometry() {
        let targetSize = computeTargetCapsuleSize(for: frameState)
        guard targetSize.width > 1 && targetSize.height > 1 else {
            currentCapsuleRect = .zero
            currentGripRect = .zero
            smoothedCapsuleSize = .zero
            onCapsuleGeometryChanged?(.zero, .zero)
            return
        }

        smoothedCapsuleSize = targetSize

        let gripSize = DesktopPanelGeometry.gripSize
        let gripTop: CGFloat = 4
        let gripRect = CGRect(
            x: floor((bounds.width - gripSize.width) * 0.5),
            y: gripTop,
            width: gripSize.width,
            height: gripSize.height
        )

        let capsuleY = DesktopPanelGeometry.gripSlotHeight + 4
        let capsuleRect = CGRect(
            x: floor((bounds.width - targetSize.width) * 0.5),
            y: capsuleY,
            width: ceil(targetSize.width),
            height: ceil(targetSize.height)
        )

        currentCapsuleRect = capsuleRect
        currentGripRect = gripRect
        onCapsuleGeometryChanged?(capsuleRect, gripRect)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard frameState.stage != .hidden else { return }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        if currentCapsuleRect.isEmpty {
            updateCapsuleGeometry()
        }
        guard !currentCapsuleRect.isEmpty else { return }

        let palette = DesktopLyricsPalette.resolve(mode: appearanceMode, effectiveAppearance: effectiveAppearance)

        if interactionState.showGripPill {
            drawGripPill(in: ctx, rect: currentGripRect, palette: palette, highlighted: interactionState.isDragReady)
        }

        drawCapsuleBackdrop(in: ctx, rect: currentCapsuleRect, palette: palette)

        ctx.saveGState()
        let cornerRadius = min(20, currentCapsuleRect.height * 0.42)
        let clipPath = CGPath(roundedRect: currentCapsuleRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        ctx.addPath(clipPath)
        ctx.clip()

        switch frameState.stage {
        case .hidden:
            break

        case .intro(let title, let artist), .interlude(let title, let artist, _):
            drawMetaStage(
                in: ctx,
                capsuleRect: currentCapsuleRect,
                title: title,
                artist: artist,
                palette: palette
            )

        case .lyric:
            drawLyricStage(in: ctx, capsuleRect: currentCapsuleRect, palette: palette)
        }

        if frameState.isPaused {
            drawPauseBadge(in: ctx, capsuleRect: currentCapsuleRect, palette: palette)
        }

        ctx.restoreGState()
    }

    private func drawCapsuleBackdrop(in ctx: CGContext, rect: CGRect, palette: DesktopLyricsPalette) {
        let radius = min(20, rect.height * 0.42)
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

        // Elevation shadow + frosted surface fill
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: palette.isDark ? -6 : -4),
            blur: palette.isDark ? 20 : 16,
            color: palette.capsuleShadow.cgColor
        )
        ctx.addPath(path)
        ctx.setFillColor(palette.capsuleFill.cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        // Subtle inner top specular rim for tactile glass craft
        ctx.saveGState()
        let innerRect = rect.insetBy(dx: 0.75, dy: 0.75)
        let innerRadius = max(2, radius - 0.75)
        let innerPath = CGPath(roundedRect: innerRect, cornerWidth: innerRadius, cornerHeight: innerRadius, transform: nil)
        ctx.addPath(innerPath)
        ctx.setStrokeColor(palette.capsuleTopHighlight.cgColor)
        ctx.setLineWidth(0.75)
        ctx.strokePath()
        ctx.restoreGState()

        // Crisp hairline outer border
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setStrokeColor(palette.capsuleBorder.cgColor)
        ctx.setLineWidth(0.75)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawGripPill(in ctx: CGContext, rect: CGRect, palette: DesktopLyricsPalette, highlighted: Bool) {
        let radius = rect.height * 0.5
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -2),
            blur: 8,
            color: palette.capsuleShadow.cgColor
        )
        ctx.addPath(path)
        ctx.setFillColor(palette.gripFill.cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(path)
        ctx.setStrokeColor((highlighted ? palette.accentDot : palette.gripBorder).cgColor)
        ctx.setLineWidth(highlighted ? 1.1 : 0.75)
        ctx.strokePath()

        // Three subtle minimalist grip dots/bars
        let barColor = (highlighted ? palette.accentDot : palette.gripBars).cgColor
        ctx.setFillColor(barColor)
        let barWidth: CGFloat = 24
        let barHeight: CGFloat = 2.0
        let barX = rect.midX - barWidth * 0.5
        let topBarY = rect.midY - 2.6
        let botBarY = rect.midY + 0.8

        let topBar = CGPath(roundedRect: CGRect(x: barX, y: topBarY, width: barWidth, height: barHeight), cornerWidth: 1, cornerHeight: 1, transform: nil)
        let botBar = CGPath(roundedRect: CGRect(x: barX, y: botBarY, width: barWidth, height: barHeight), cornerWidth: 1, cornerHeight: 1, transform: nil)
        ctx.addPath(topBar)
        ctx.addPath(botBar)
        ctx.fillPath()
        ctx.restoreGState()
    }

    private func drawPauseBadge(in ctx: CGContext, capsuleRect: CGRect, palette: DesktopLyricsPalette) {
        let badgeSize: CGFloat = 20
        let badgeRect = CGRect(
            x: capsuleRect.maxX - badgeSize - 11,
            y: capsuleRect.minY + 10,
            width: badgeSize,
            height: badgeSize
        )
        let circle = CGPath(ellipseIn: badgeRect, transform: nil)

        ctx.saveGState()
        ctx.addPath(circle)
        ctx.setFillColor(palette.pauseBadgeFill.cgColor)
        ctx.fillPath()
        ctx.addPath(circle)
        ctx.setStrokeColor(palette.pauseBadgeStroke.cgColor)
        ctx.setLineWidth(0.75)
        ctx.strokePath()

        // Crisp two-bar pause glyph
        let barW: CGFloat = 2.4
        let barH: CGFloat = 8.4
        let gap: CGFloat = 2.6
        let leftX = badgeRect.midX - gap * 0.5 - barW
        let rightX = badgeRect.midX + gap * 0.5
        let barY = badgeRect.midY - barH * 0.5

        ctx.setFillColor(palette.pauseBadgeGlyph.cgColor)
        ctx.addPath(CGPath(roundedRect: CGRect(x: leftX, y: barY, width: barW, height: barH), cornerWidth: 1, cornerHeight: 1, transform: nil))
        ctx.addPath(CGPath(roundedRect: CGRect(x: rightX, y: barY, width: barW, height: barH), cornerWidth: 1, cornerHeight: 1, transform: nil))
        ctx.fillPath()
        ctx.restoreGState()
    }

    private func drawMetaStage(
        in ctx: CGContext,
        capsuleRect: CGRect,
        title: String,
        artist: String,
        palette: DesktopLyricsPalette
    ) {
        let header = formatMetaHeader(title: title, artist: artist)
        let dotDiameter: CGFloat = 5.5
        let dotSpacing: CGFloat = 6.0
        let dotsTotalWidth = dotDiameter * 3 + dotSpacing * 2

        let attrs: [NSAttributedString.Key: Any] = [
            .font: LyricLayoutCache.metaTitleFont,
            .foregroundColor: palette.metaText,
            .kern: -0.15,
        ]
        let textSize = header.isEmpty ? .zero : (header as NSString).size(withAttributes: attrs)
        let gap: CGFloat = header.isEmpty ? 0 : 12
        let groupWidth = dotsTotalWidth + gap + textSize.width
        let startX = capsuleRect.midX - groupWidth * 0.5

        // Three calm musical dots
        for idx in 0..<3 {
            let dotAlpha: CGFloat
            if frameState.isPlaying && !frameState.reducedMotion {
                let wave = sin(frameState.interludePhase * 3.1 - Double(idx) * 0.72)
                dotAlpha = CGFloat(0.45 + 0.52 * (wave * 0.5 + 0.5))
            } else {
                dotAlpha = 0.65
            }
            let x = startX + CGFloat(idx) * (dotDiameter + dotSpacing)
            let y = capsuleRect.midY - dotDiameter * 0.5
            ctx.saveGState()
            ctx.setFillColor(palette.accentDot.withAlphaComponent(dotAlpha).cgColor)
            ctx.fillEllipse(in: CGRect(x: x, y: y, width: dotDiameter, height: dotDiameter))
            ctx.restoreGState()
        }

        if !header.isEmpty {
            let textOrigin = CGPoint(
                x: startX + dotsTotalWidth + gap,
                y: capsuleRect.midY - textSize.height * 0.5 - 0.5
            )
            (header as NSString).draw(at: textOrigin, withAttributes: attrs)
        }
    }

    private func drawLyricStage(in ctx: CGContext, capsuleRect: CGRect, palette: DesktopLyricsPalette) {
        let t = frameState.reducedMotion ? 1.0 : frameState.transitionProgress

        // Draw outgoing line gliding cleanly upward & fading out quickly before incoming settles.
        if let outgoing = frameState.outgoingLine, t < 0.38 {
            let outProgress = t / 0.38
            let outAlpha = CGFloat(max(0.0, 1.0 - easeOutCubic(outProgress)))
            let outOffsetY = -CGFloat(easeOutCubic(outProgress)) * 18.0
            drawSingleLine(
                outgoing,
                progresses: frameState.outgoingWordProgresses,
                in: ctx,
                capsuleRect: capsuleRect,
                yOffset: outOffsetY,
                alpha: outAlpha,
                palette: palette
            )
        }

        // Draw incoming / active line gliding gently into center with crisp separation.
        if let active = frameState.activeLine {
            let inAlpha: CGFloat
            let inOffsetY: CGFloat
            if t < 1.0 && frameState.outgoingLine != nil {
                if t <= 0.22 {
                    inAlpha = 0.0
                    inOffsetY = 14.0
                } else {
                    let ramp = max(0.0, min(1.0, (t - 0.22) / 0.78))
                    let inEased = easeOutCubic(ramp)
                    inAlpha = CGFloat(inEased)
                    inOffsetY = CGFloat(1.0 - inEased) * 14.0
                }
            } else {
                inAlpha = 1.0
                inOffsetY = 0.0
            }

            drawSingleLine(
                active,
                progresses: frameState.activeWordProgresses,
                in: ctx,
                capsuleRect: capsuleRect,
                yOffset: inOffsetY,
                alpha: inAlpha,
                palette: palette
            )
        }
    }

    private func drawSingleLine(
        _ line: NormalizedLine,
        progresses: [Double],
        in ctx: CGContext,
        capsuleRect: CGRect,
        yOffset: CGFloat,
        alpha: CGFloat,
        palette: DesktopLyricsPalette
    ) {
        guard alpha > 0.01 else { return }
        let measured = layoutCache.measure(line: line, maxTextWidth: maxTextWidth)

        let pauseShift: CGFloat = frameState.isPaused ? -7.0 : 0.0
        let containerWidth = measured.textContainer.size.width
        let originX = floor(capsuleRect.midX - containerWidth * 0.5 + pauseShift)
        let originY = floor(capsuleRect.midY - measured.contentSize.height * 0.5 + yOffset)
        let primaryOrigin = CGPoint(x: originX, y: originY)

        ctx.saveGState()
        ctx.setAlpha(alpha)

        let fullGlyphRange = measured.layoutManager.glyphRange(for: measured.textContainer)
        let fullCharRange = NSRange(location: 0, length: measured.textStorage.length)

        if !line.hasWordTiming {
            // Clean line-level rendering without fabricated word timings.
            drawPrimaryText(
                measured: measured,
                glyphRange: fullGlyphRange,
                charRange: fullCharRange,
                origin: primaryOrigin,
                color: palette.lyricLineOnly,
                shadowColor: palette.lyricTextShadow,
                shadowBlur: palette.isDark ? 3.5 : 1.5,
                shadowOffsetY: palette.isDark ? -1.0 : -0.5,
                in: ctx
            )
        } else {
            let anyLit = progresses.contains { $0 > 0.0001 }
            let allLit = !progresses.isEmpty && progresses.allSatisfy { $0 >= 0.9999 }

            if allLit {
                drawPrimaryText(
                    measured: measured,
                    glyphRange: fullGlyphRange,
                    charRange: fullCharRange,
                    origin: primaryOrigin,
                    color: palette.lyricSung,
                    shadowColor: palette.isDark ? palette.lyricSungGlow : palette.lyricTextShadow,
                    shadowBlur: palette.isDark ? 6.5 : 1.8,
                    shadowOffsetY: palette.isDark ? -0.5 : -0.5,
                    in: ctx
                )
            } else {
                // Pass 1: Unsung base text (full string, immutable kerning & wrapping).
                drawPrimaryText(
                    measured: measured,
                    glyphRange: fullGlyphRange,
                    charRange: fullCharRange,
                    origin: primaryOrigin,
                    color: palette.lyricUnsung,
                    shadowColor: palette.lyricTextShadow.withAlphaComponent(palette.isDark ? 0.45 : 0.55),
                    shadowBlur: palette.isDark ? 2.5 : 1.2,
                    shadowOffsetY: -0.5,
                    in: ctx
                )

                // Pass 2: True word-timeline continuous sweep masked strictly to glyph boxes.
                if anyLit {
                    drawWordSweptHighlight(
                        in: ctx,
                        measured: measured,
                        glyphRange: fullGlyphRange,
                        charRange: fullCharRange,
                        origin: primaryOrigin,
                        progresses: progresses,
                        palette: palette,
                        reducedMotion: frameState.reducedMotion
                    )
                }
            }
        }

        // Translation line directly beneath primary lyric.
        if let transStorage = measured.translationStorage,
           let transLayout = measured.translationLayoutManager,
           let transContainer = measured.translationContainer {
            let transOrigin = CGPoint(
                x: originX,
                y: originY + measured.primaryUsedRect.height + LyricLayoutCache.translationGap
            )
            let transRange = NSRange(location: 0, length: transStorage.length)
            let transGlyphs = transLayout.glyphRange(for: transContainer)

            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -0.5),
                blur: palette.isDark ? 2.5 : 1.0,
                color: palette.lyricTextShadow.withAlphaComponent(0.6).cgColor
            )
            transStorage.addAttribute(.foregroundColor, value: palette.translation, range: transRange)
            transLayout.drawGlyphs(forGlyphRange: transGlyphs, at: transOrigin)
            ctx.restoreGState()
        }

        ctx.restoreGState()
    }

    private func drawPrimaryText(
        measured: MeasuredLyricLine,
        glyphRange: NSRange,
        charRange: NSRange,
        origin: CGPoint,
        color: NSColor,
        shadowColor: NSColor,
        shadowBlur: CGFloat,
        shadowOffsetY: CGFloat,
        in ctx: CGContext
    ) {
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: shadowOffsetY),
            blur: shadowBlur,
            color: shadowColor.cgColor
        )
        measured.textStorage.addAttribute(.foregroundColor, value: color, range: charRange)
        measured.layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: origin)
        ctx.restoreGState()
    }

    /// Draws the sung highlight layer strictly bounded to each word's glyph boxes:
    /// - Completed words + solid portion of the sweeping word are clipped via an exact `CGPath`.
    /// - The active leading edge gets a narrow feathered transparency strip strictly inside the
    ///   active word's bounding rect, so word gaps never leak highlight onto upcoming words.
    private func drawWordSweptHighlight(
        in ctx: CGContext,
        measured: MeasuredLyricLine,
        glyphRange: NSRange,
        charRange: NSRange,
        origin: CGPoint,
        progresses: [Double],
        palette: DesktopLyricsPalette,
        reducedMotion: Bool
    ) {
        let verticalPad: CGFloat = 5.0
        let solidPath = CGMutablePath()
        var hasSolidArea = false
        var featherStrips: [CGRect] = []

        for (index, boxes) in measured.wordBoxes.enumerated() where index < progresses.count {
            let progress = progresses[index]
            guard progress > 0.0001, !boxes.isEmpty else { continue }

            if reducedMotion || progress >= 0.9999 {
                for rawRect in boxes {
                    let rect = rawRect
                        .offsetBy(dx: origin.x, dy: origin.y)
                        .insetBy(dx: -0.25, dy: -verticalPad)
                    solidPath.addRect(rect)
                    hasSolidArea = true
                }
                continue
            }

            let totalWidth = boxes.reduce(CGFloat(0)) { $0 + $1.width }
            var remaining = CGFloat(progress) * totalWidth

            for rawRect in boxes {
                guard remaining > 0.01 else { break }
                let rect = rawRect
                    .offsetBy(dx: origin.x, dy: origin.y)
                    .insetBy(dx: 0, dy: -verticalPad)

                if remaining >= rawRect.width {
                    solidPath.addRect(rect.insetBy(dx: -0.25, dy: 0))
                    hasSolidArea = true
                    remaining -= rawRect.width
                } else {
                    let feather = min(6.0, max(2.0, rawRect.width * 0.24))
                    let sweepX = rect.minX + remaining
                    let gradStartX = max(rect.minX, sweepX - feather * 0.5)
                    let gradEndX = min(rect.maxX, sweepX + feather * 0.5)

                    if gradStartX > rect.minX {
                        solidPath.addRect(CGRect(x: rect.minX, y: rect.minY, width: gradStartX - rect.minX, height: rect.height))
                        hasSolidArea = true
                    }

                    if gradEndX > gradStartX {
                        featherStrips.append(CGRect(x: gradStartX, y: rect.minY, width: gradEndX - gradStartX, height: rect.height))
                    }
                    remaining = 0
                }
            }
        }

        let sungShadow = palette.isDark ? palette.lyricSungGlow : palette.lyricTextShadow
        let sungBlur: CGFloat = palette.isDark ? 6.5 : 1.8

        if hasSolidArea {
            ctx.saveGState()
            ctx.addPath(solidPath)
            ctx.clip()
            drawPrimaryText(
                measured: measured,
                glyphRange: glyphRange,
                charRange: charRange,
                origin: origin,
                color: palette.lyricSung,
                shadowColor: sungShadow,
                shadowBlur: sungBlur,
                shadowOffsetY: -0.5,
                in: ctx
            )
            ctx.restoreGState()
        }

        if !featherStrips.isEmpty {
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let colors = [
                CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1])!,
                CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0])!,
            ] as CFArray
            let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0])

            for strip in featherStrips {
                ctx.saveGState()
                ctx.clip(to: strip)
                ctx.beginTransparencyLayer(in: strip, auxiliaryInfo: nil)
                drawPrimaryText(
                    measured: measured,
                    glyphRange: glyphRange,
                    charRange: charRange,
                    origin: origin,
                    color: palette.lyricSung,
                    shadowColor: sungShadow,
                    shadowBlur: sungBlur,
                    shadowOffsetY: -0.5,
                    in: ctx
                )
                if let gradient {
                    ctx.setBlendMode(.destinationIn)
                    ctx.drawLinearGradient(
                        gradient,
                        start: CGPoint(x: strip.minX, y: strip.midY),
                        end: CGPoint(x: strip.maxX, y: strip.midY),
                        options: []
                    )
                }
                ctx.endTransparencyLayer()
                ctx.restoreGState()
            }
        }
    }

    private func formatMetaHeader(title: String, artist: String) -> String {
        switch (title.isEmpty, artist.isEmpty) {
        case (false, false):
            return "\(title) · \(artist)"
        case (false, true):
            return title
        case (true, false):
            return artist
        case (true, true):
            return ""
        }
    }

    private func easeOutCubic(_ x: Double) -> Double {
        let clamped = min(1.0, max(0.0, x))
        let inv = 1.0 - clamped
        return 1.0 - inv * inv * inv
    }

    // MARK: Offscreen Rendering Helper (for headless visual tests)

    func renderOffscreenBitmap(scale: CGFloat = 2.0) -> NSBitmapImageRep? {
        let pixelWidth = max(1, Int((bounds.width * scale).rounded()))
        let pixelHeight = max(1, Int((bounds.height * scale).rounded()))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = bounds.size

        guard let baseContext = NSGraphicsContext(bitmapImageRep: rep) else {
            return nil
        }
        let cg = baseContext.cgContext
        cg.saveGState()
        cg.translateBy(x: 0, y: bounds.height)
        cg.scaleBy(x: 1, y: -1)
        let flippedContext = NSGraphicsContext(cgContext: cg, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = flippedContext
        draw(bounds)
        NSGraphicsContext.restoreGraphicsState()
        cg.restoreGState()
        return rep
    }
}

// MARK: - Container View with Live Behind-Window Vibrancy

@MainActor
private final class DesktopLyricsContainerView: NSView {
    override var isFlipped: Bool { true }

    let vibrancyView = NSVisualEffectView()
    let canvasView = DesktopLyricsCanvasView()
    private let maskLayer = CAShapeLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        vibrancyView.blendingMode = .behindWindow
        vibrancyView.state = .active
        vibrancyView.material = .popover
        vibrancyView.wantsLayer = true
        vibrancyView.layer?.mask = maskLayer
        vibrancyView.frame = bounds
        vibrancyView.autoresizingMask = [.width, .height]

        canvasView.frame = bounds
        canvasView.autoresizingMask = [.width, .height]

        addSubview(vibrancyView)
        addSubview(canvasView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func syncVibrancy(capsuleRect: CGRect, isDark: Bool) {
        vibrancyView.material = isDark ? .hudWindow : .popover
        vibrancyView.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)

        guard !capsuleRect.isEmpty else {
            vibrancyView.isHidden = true
            maskLayer.path = nil
            return
        }

        vibrancyView.isHidden = false
        let radius = min(20, capsuleRect.height * 0.42)
        // Layer coordinates match flipped view geometry when bounds are synced.
        maskLayer.frame = vibrancyView.bounds
        maskLayer.path = CGPath(roundedRect: capsuleRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
}

// MARK: - Public Entry Point

@MainActor
final class DesktopLyricsPanel {
    private let headless: Bool
    private let engine = DesktopLyricsEngine()
    private let containerView: DesktopLyricsContainerView
    private var window: FloatingLyricsWindow?

    private var reduceMotionOverride: Bool?
    private var lowPowerOverride: Bool?
    private var appearanceOverride: DesktopAppearanceMode = .system

    private var timer: Timer?
    private var activeRefreshTier: DesktopRefreshTier = .stopped
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var workspaceObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var appearanceObservation: NSKeyValueObservation?

    private var isClosed: Bool = false
    private var isWindowVisible: Bool = false
    private var isDragging: Bool = false
    private var hasUserDraggedPosition: Bool = false
    private var interactionState = DesktopInteractionState(
        isHoveringPanel: false,
        showGripPill: false,
        isDragReady: false,
        ignoresMouseEvents: true
    )

    // MARK: Required Public API

    convenience init() {
        self.init(headless: false)
    }

    /// Designated initializer supporting headless offscreen testing without creating or displaying any window.
    init(
        headless: Bool,
        panelSize: CGSize = CGSize(width: DesktopPanelGeometry.defaultWidth, height: DesktopPanelGeometry.defaultHeight),
        reduceMotionOverride: Bool? = nil,
        lowPowerOverride: Bool? = nil,
        appearanceMode: DesktopAppearanceMode = .system
    ) {
        self.headless = headless
        self.reduceMotionOverride = reduceMotionOverride
        self.lowPowerOverride = lowPowerOverride
        self.appearanceOverride = appearanceMode

        let initialRect = CGRect(origin: .zero, size: panelSize)
        self.containerView = DesktopLyricsContainerView(frame: initialRect)
        self.containerView.canvasView.appearanceMode = appearanceMode

        let initialReduced = reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        engine.setReducedMotion(initialReduced, nowSec: CACurrentMediaTime())

        wireCanvasCallbacks()

        if !headless {
            setupWindow(panelSize: panelSize)
            installObservers()
        }
    }

    func update(_ snapshot: DesktopSnapshot) {
        update(snapshot, nowSec: CACurrentMediaTime())
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true

        stopTimer()
        removeInteractionMonitors()
        removeObservers()

        engine.reset()
        containerView.canvasView.clearCaches()

        if let window {
            window.orderOut(nil)
            window.close()
        }
        window = nil
        isWindowVisible = false
    }

    // MARK: Internal Testability Entry Points

    var canvasView: DesktopLyricsCanvasView { containerView.canvasView }
    var currentRefreshTier: DesktopRefreshTier { activeRefreshTier }
    var isCurrentlyVisible: Bool { isWindowVisible }
    var currentInteractionState: DesktopInteractionState { interactionState }
    var currentEngine: DesktopLyricsEngine { engine }

    func update(_ snapshot: DesktopSnapshot, nowSec: Double) {
        guard !isClosed else { return }
        let trackChanged = engine.apply(snapshot, nowSec: nowSec)
        if trackChanged {
            containerView.canvasView.clearCaches()
        }
        syncPresentation(nowSec: nowSec, forceRedraw: trackChanged)
    }

    func advanceForTesting(nowSec: Double) {
        guard !isClosed else { return }
        engine.tick(nowSec: nowSec)
        syncPresentation(nowSec: nowSec, forceRedraw: false)
    }

    func setReducedMotionForTesting(_ reduced: Bool, nowSec: Double) {
        reduceMotionOverride = reduced
        engine.setReducedMotion(reduced, nowSec: nowSec)
        syncPresentation(nowSec: nowSec, forceRedraw: true)
    }

    func setLowPowerModeForTesting(_ lowPower: Bool) {
        lowPowerOverride = lowPower
        reconcileTimer()
    }

    func setAppearanceModeForTesting(_ mode: DesktopAppearanceMode) {
        appearanceOverride = mode
        containerView.canvasView.appearanceMode = mode
        syncPresentation(nowSec: CACurrentMediaTime(), forceRedraw: true)
    }

    func setInteractionForTesting(_ state: DesktopInteractionState) {
        interactionState = state
        window?.ignoresMouseEvents = state.ignoresMouseEvents
        syncPresentation(nowSec: CACurrentMediaTime(), forceRedraw: true)
    }

    // MARK: Window & Observers Setup

    private func setupWindow(panelSize: CGSize) {
        let visibleFrame = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let clampedWidth = min(panelSize.width, max(360, visibleFrame.width - 48))
        let resolvedSize = CGSize(width: clampedWidth, height: panelSize.height)
        let origin = DesktopPanelGeometry.defaultOrigin(for: resolvedSize, visibleFrame: visibleFrame)

        let panel = FloatingLyricsWindow(contentRect: CGRect(origin: origin, size: resolvedSize))
        containerView.frame = CGRect(origin: .zero, size: resolvedSize)
        panel.contentView = containerView
        panel.alphaValue = 0.0
        self.window = panel
    }

    private func wireCanvasCallbacks() {
        containerView.canvasView.onCapsuleGeometryChanged = { [weak self] capsuleRect, _ in
            guard let self else { return }
            let palette = DesktopLyricsPalette.resolve(
                mode: self.appearanceOverride,
                effectiveAppearance: self.containerView.effectiveAppearance
            )
            self.containerView.syncVibrancy(capsuleRect: capsuleRect, isDark: palette.isDark)
        }

        containerView.canvasView.onDragBegan = { [weak self] in
            guard let self else { return }
            self.isDragging = true
            self.hasUserDraggedPosition = true
            self.updateInteractionFromPointer()
        }

        containerView.canvasView.onDragDelta = { [weak self] delta in
            guard let self, let window = self.window else { return }
            let proposed = CGPoint(
                x: window.frame.origin.x + delta.width,
                y: window.frame.origin.y + delta.height
            )
            let frames = NSScreen.screens.map(\.visibleFrame)
            let clamped = DesktopPanelGeometry.clampOrigin(proposed, panelSize: window.frame.size, visibleFrames: frames)
            window.setFrameOrigin(clamped)
        }

        containerView.canvasView.onDragEnded = { [weak self] in
            guard let self else { return }
            self.isDragging = false
            self.updateInteractionFromPointer()
        }

        containerView.canvasView.onResetPositionRequested = { [weak self] in
            guard let self, let window = self.window else { return }
            self.hasUserDraggedPosition = false
            let screenFrame = (window.screen ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
            let origin = DesktopPanelGeometry.defaultOrigin(for: window.frame.size, visibleFrame: screenFrame)
            window.setFrameOrigin(origin)
        }
    }

    private func installObservers() {
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.reduceMotionOverride == nil else { return }
                let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                self.engine.setReducedMotion(reduced, nowSec: CACurrentMediaTime())
                self.syncPresentation(nowSec: CACurrentMediaTime(), forceRedraw: true)
            }
        }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.repositionForScreenChange()
            }
        }

        appearanceObservation = NSApp?.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.appearanceOverride == .system else { return }
                self.syncPresentation(nowSec: CACurrentMediaTime(), forceRedraw: true)
            }
        }
    }

    private func removeObservers() {
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        appearanceObservation?.invalidate()
        appearanceObservation = nil
    }

    private func repositionForScreenChange() {
        guard let window else { return }
        let frames = NSScreen.screens.map(\.visibleFrame)
        guard !frames.isEmpty else { return }
        if hasUserDraggedPosition {
            let clamped = DesktopPanelGeometry.clampOrigin(window.frame.origin, panelSize: window.frame.size, visibleFrames: frames)
            window.setFrameOrigin(clamped)
        } else {
            let mainFrame = NSScreen.main?.visibleFrame ?? frames[0]
            let origin = DesktopPanelGeometry.defaultOrigin(for: window.frame.size, visibleFrame: mainFrame)
            window.setFrameOrigin(origin)
        }
    }

    // MARK: Click-Through & Hover Drag Monitors

    private func installInteractionMonitorsIfNeeded() {
        guard !headless, globalMouseMonitor == nil, localMouseMonitor == nil else { return }

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .flagsChanged]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateInteractionFromPointer()
            }
        }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .flagsChanged]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.updateInteractionFromPointer()
            }
            return event
        }
    }

    private func removeInteractionMonitors() {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
    }

    private func updateInteractionFromPointer() {
        guard !headless, isWindowVisible, let window else { return }

        let screenPoint = NSEvent.mouseLocation
        let optionDown = NSEvent.modifierFlags.contains(.option)

        let localPoint: CGPoint?
        if window.frame.contains(screenPoint) {
            let winPoint = window.convertPoint(fromScreen: screenPoint)
            localPoint = containerView.canvasView.convert(winPoint, from: nil)
        } else {
            localPoint = nil
        }

        let next = DesktopPanelGeometry.evaluateInteraction(
            mouseInView: localPoint,
            optionKeyDown: optionDown,
            isDragging: isDragging,
            gripRect: containerView.canvasView.currentGripRect,
            capsuleRect: containerView.canvasView.currentCapsuleRect
        )

        guard next != interactionState else { return }
        interactionState = next
        window.ignoresMouseEvents = next.ignoresMouseEvents
        if !isDragging {
            if next.isDragReady {
                NSCursor.openHand.set()
            } else {
                NSCursor.arrow.set()
            }
        }

        let frame = engine.renderFrame(nowSec: CACurrentMediaTime())
        containerView.canvasView.update(frame: frame, interaction: interactionState)
    }

    // MARK: Presentation & Adaptive Timer

    private func syncPresentation(nowSec: Double, forceRedraw: Bool) {
        let frame = engine.renderFrame(nowSec: nowSec)
        let shouldBeVisible = (frame.stage != .hidden)

        if shouldBeVisible != isWindowVisible {
            isWindowVisible = shouldBeVisible
            applyVisibility(visible: shouldBeVisible, reducedMotion: frame.reducedMotion)
        }

        containerView.canvasView.update(frame: frame, interaction: interactionState, force: forceRedraw)
        reconcileTimer()
    }

    private func applyVisibility(visible: Bool, reducedMotion: Bool) {
        if visible {
            installInteractionMonitorsIfNeeded()
            guard !headless, let window else { return }
            window.ignoresMouseEvents = interactionState.ignoresMouseEvents
            window.orderFrontRegardless()
            if reducedMotion {
                window.alphaValue = 1.0
            } else {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.18
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    window.animator().alphaValue = 1.0
                }
            }
        } else {
            isDragging = false
            interactionState = DesktopInteractionState(
                isHoveringPanel: false,
                showGripPill: false,
                isDragReady: false,
                ignoresMouseEvents: true
            )
            removeInteractionMonitors()
            guard !headless, let window else { return }
            window.ignoresMouseEvents = true
            if reducedMotion {
                window.alphaValue = 0.0
                window.orderOut(nil)
            } else {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.20
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                    window.animator().alphaValue = 0.0
                }, completionHandler: { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self, !self.isWindowVisible else { return }
                        self.window?.orderOut(nil)
                    }
                })
            }
        }
    }

    private func reconcileTimer() {
        let desiredTier = engine.recommendedRefreshTier()
        let isLowPower = lowPowerOverride ?? ProcessInfo.processInfo.isLowPowerModeEnabled
        guard desiredTier != activeRefreshTier || (desiredTier != .stopped && timer == nil && !headless) else {
            return
        }

        activeRefreshTier = desiredTier
        stopTimer()

        guard !headless, let interval = desiredTier.interval(lowPowerMode: isLowPower) else {
            return
        }

        let newTimer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isClosed else { return }
                let now = CACurrentMediaTime()
                self.engine.tick(nowSec: now)
                self.syncPresentation(nowSec: now, forceRedraw: false)
            }
        }
        newTimer.tolerance = desiredTier == .activeSweep ? 0.002 : 0.015
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}
