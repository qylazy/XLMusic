import AppKit
import Foundation

@MainActor
private final class TestRunner {
    private var passed = 0
    private var failed = 0
    private let outputDir: URL

    init(outputDir: URL) {
        self.outputDir = outputDir
    }

    private func expect(_ condition: @autoclosure () -> Bool, _ message: String, file: StaticString = #file, line: UInt = #line) {
        if condition() {
            passed += 1
        } else {
            failed += 1
            fputs("FAIL [\(file):\(line)] \(message)\n", stderr)
        }
    }

    private func expectApprox(_ lhs: Double, _ rhs: Double, tol: Double = 0.01, _ message: String, file: StaticString = #file, line: UInt = #line) {
        expect(abs(lhs - rhs) <= tol, "\(message) (got \(lhs), expected \(rhs) ± \(tol))", file: file, line: line)
    }

    func runAll() -> Int32 {
        do {
            try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        } catch {
            fputs("Failed to create output directory: \(error)\n", stderr)
            return 1
        }

        print("=== XLMusic Desktop Lyrics Panel: Logic & Offscreen Visual Verification ===")
        testTimelineAndWordValidation()
        testContinuousWordSweepAndGaps()
        testPauseSeekAndJitterDampening()
        testTrackChangeImmediateAlignment()
        testLineSwitchingTransitionAndReduceMotion()
        testEmptyContentIntroInterludeOutro()
        testAdaptiveRefreshTiersAndLowPower()
        testClickThroughDragAndScreenClamping()
        testWindowConfigurationAndLifecycle()
        testPaletteContrastRatios()
        testOffscreenVisualRenderingSuite()

        print("\nSummary: \(passed) passed, \(failed) failed.")
        print("Offscreen visual PNGs written to: \(outputDir.path)")
        return failed == 0 ? 0 : 1
    }

    // MARK: Sample Fixtures

    private func makeChineseSampleLines() -> [DesktopLine] {
        [
            DesktopLine(
                startMs: 3000,
                endMs: 6200,
                text: "海风吹过晚霞边的灯塔",
                translation: "Sea breeze drifts past the lighthouse by the sunset",
                words: [
                    DesktopWord(startMs: 3000, endMs: 3500, text: "海风"),
                    DesktopWord(startMs: 3500, endMs: 4100, text: "吹过"),
                    // Intentional 250ms word gap (词间留白)
                    DesktopWord(startMs: 4350, endMs: 5000, text: "晚霞"),
                    DesktopWord(startMs: 5000, endMs: 5400, text: "边的"),
                    DesktopWord(startMs: 5400, endMs: 6200, text: "灯塔"),
                ]
            ),
            DesktopLine(
                startMs: 6600,
                endMs: 9800,
                text: "潮声把心事轻轻卷入夜色",
                translation: "The tide gently folds our thoughts into the night",
                words: [
                    DesktopWord(startMs: 6600, endMs: 7100, text: "潮声"),
                    DesktopWord(startMs: 7100, endMs: 7600, text: "把心事"),
                    DesktopWord(startMs: 7600, endMs: 8400, text: "轻轻"),
                    DesktopWord(startMs: 8400, endMs: 9000, text: "卷入"),
                    DesktopWord(startMs: 9000, endMs: 9800, text: "夜色"),
                ]
            ),
            // Interlude gap between 9800 and 14000 (> 2400ms)
            DesktopLine(
                startMs: 14000,
                endMs: 17500,
                text: "星光落在未寄出的信笺上",
                translation: nil,
                words: [] // Line-level fallback
            ),
        ]
    }

    private func makeEnglishMultilineSample() -> DesktopLine {
        DesktopLine(
            startMs: 1000,
            endMs: 6200,
            text: "And every quiet melody remembers where the summer light used to stay",
            translation: "每一段轻柔的旋律，都记得夏日微光曾经停留的地方",
            words: [
                DesktopWord(startMs: 1000, endMs: 1350, text: "And "),
                DesktopWord(startMs: 1350, endMs: 1750, text: "every "),
                DesktopWord(startMs: 1750, endMs: 2200, text: "quiet "),
                DesktopWord(startMs: 2200, endMs: 2800, text: "melody "),
                DesktopWord(startMs: 2800, endMs: 3450, text: "remembers "),
                DesktopWord(startMs: 3450, endMs: 3850, text: "where "),
                DesktopWord(startMs: 3850, endMs: 4150, text: "the "),
                DesktopWord(startMs: 4150, endMs: 4650, text: "summer "),
                DesktopWord(startMs: 4650, endMs: 5150, text: "light "),
                DesktopWord(startMs: 5150, endMs: 5650, text: "used to "),
                DesktopWord(startMs: 5650, endMs: 6200, text: "stay"),
            ]
        )
    }

    // MARK: A. Pure Logic & State Machine Tests

    private func testTimelineAndWordValidation() {
        // Unsorted lines normalize stably in ascending startMs order, dropping empty lines
        let raw = [
            DesktopLine(startMs: 5000, endMs: 7000, text: "Second", translation: nil, words: []),
            DesktopLine(startMs: 2000, endMs: 4000, text: "   ", translation: "  ", words: []),
            DesktopLine(startMs: 1000, endMs: 3000, text: "First", translation: "第一句", words: []),
        ]
        let normalized = DesktopLyricsEngine.normalizeLines(raw)
        expect(normalized.count == 2, "Whitespace-only lines are filtered out")
        expect(normalized[0].text == "First" && normalized[1].text == "Second", "Lines are sorted by startMs")

        // Valid words pass
        let validWords = DesktopLyricsEngine.validateWords(
            [
                DesktopWord(startMs: 100, endMs: 400, text: "Hello "),
                DesktopWord(startMs: 400, endMs: 900, text: "World"),
            ],
            lineText: "Hello World",
            lineStartMs: 100,
            lineEndMs: 900
        )
        expect(validWords.count == 2, "Valid word timings accepted")
        expect(validWords[1].utf16Location == 6 && validWords[1].utf16Length == 5, "UTF-16 offsets accurate")

        // Emoji surrogate pair UTF-16 offset accuracy
        let emojiWords = DesktopLyricsEngine.validateWords(
            [
                DesktopWord(startMs: 100, endMs: 400, text: "🎵"),
                DesktopWord(startMs: 400, endMs: 800, text: "歌"),
            ],
            lineText: "🎵歌",
            lineStartMs: 100,
            lineEndMs: 800
        )
        expect(emojiWords.count == 2 && emojiWords[0].utf16Length == 2 && emojiWords[1].utf16Location == 2, "Emoji UTF-16 surrogate lengths handled cleanly")

        // Mismatched text falls back to line-level
        let mismatched = DesktopLyricsEngine.validateWords(
            [DesktopWord(startMs: 100, endMs: 500, text: "Wrong")],
            lineText: "Actual",
            lineStartMs: 100,
            lineEndMs: 500
        )
        expect(mismatched.isEmpty, "Mismatched word concatenation falls back to line-level")

        // Non-monotonic starts fall back to line-level
        let nonMonotonic = DesktopLyricsEngine.validateWords(
            [
                DesktopWord(startMs: 500, endMs: 700, text: "A"),
                DesktopWord(startMs: 300, endMs: 600, text: "B"),
            ],
            lineText: "AB",
            lineStartMs: 300,
            lineEndMs: 700
        )
        expect(nonMonotonic.isEmpty, "Non-monotonic word starts fall back to line-level")

        // Single whole-sentence stub falls back to line-level (never fabricates per-char sweep)
        let wholeLineStub = DesktopLyricsEngine.validateWords(
            [DesktopWord(startMs: 1000, endMs: 5000, text: "这是一整句没有分段的歌词")],
            lineText: "这是一整句没有分段的歌词",
            lineStartMs: 1000,
            lineEndMs: 5000
        )
        expect(wholeLineStub.isEmpty, "Single whole-line segment falls back to line-level")
    }

    private func testContinuousWordSweepAndGaps() {
        let engine = DesktopLyricsEngine()
        let lines = makeChineseSampleLines()

        engine.apply(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 3800, lines: lines), nowSec: 10.0)
        let f1 = engine.renderFrame(nowSec: 10.0)
        expect(f1.stage == .lyric(lineIndex: 0), "Active line resolves to index 0 at 3800ms")
        expectApprox(f1.activeWordProgresses[0], 1.0, "Word 0 fully lit at 3800ms")
        expectApprox(f1.activeWordProgresses[1], 0.5, "Word 1 half swept at 3800ms (3500..4100)")
        expectApprox(f1.activeWordProgresses[2], 0.0, "Word 2 unlit at 3800ms")

        // Advance into the 250ms word gap (4100..4350) via normal player updates -> at 4250ms word 2 must still be 0.0!
        engine.apply(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 4250, lines: lines), nowSec: 10.45)
        let fGap = engine.renderFrame(nowSec: 10.45)
        expectApprox(fGap.activeWordProgresses[1], 1.0, "Word 1 complete at 4250ms")
        expectApprox(fGap.activeWordProgresses[2], 0.0, "Word gap holds next word at 0.0 (词间留白)")

        // Advance into word 2 (4350..5000) -> at 4675ms progress == 0.5
        engine.apply(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 4550, lines: lines), nowSec: 10.75)
        engine.tick(nowSec: 10.875) // +125ms local interpolation within 260ms horizon -> 4675ms
        let fWord2 = engine.renderFrame(nowSec: 10.875)
        expectApprox(fWord2.activeWordProgresses[2], 0.5, "Word 2 resumes continuous sweep at 4675ms")

        // Buffer stall protection: without fresh snapshots, clock halts at +260ms horizon and sleeps timer
        engine.tick(nowSec: 12.0)
        expectApprox(engine.renderedMs, 4550.0 + DesktopLyricsEngine.extrapolationHorizonMs, tol: 0.5, "Clock caps extrapolation at 260ms buffer horizon")
        expect(engine.recommendedRefreshTier() == .stopped, "Buffer stall at horizon stops 60Hz timer cleanly")
    }

    private func testPauseSeekAndJitterDampening() {
        let engine = DesktopLyricsEngine()
        let lines = makeChineseSampleLines()

        // Playing at 3500ms
        engine.apply(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 3500, lines: lines), nowSec: 20.0)
        engine.tick(nowSec: 20.20) // predicted renderedMs = 3700ms
        expectApprox(engine.renderedMs, 3700.0, tol: 1.0, "Clock advances smoothly while playing")

        // Small jitter (+20ms within 55ms threshold) gets gently dampened instead of snapping abruptly
        engine.apply(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 3720, lines: lines), nowSec: 20.20)
        expectApprox(engine.renderedMs, 3704.4, tol: 0.5, "Small jitter dampened smoothly")

        // Pause freezes immediately at exact snapshot positionMs
        engine.apply(DesktopSnapshot(title: "夜航", artist: "林海", playing: false, positionMs: 4600, lines: lines), nowSec: 21.0)
        expectApprox(engine.renderedMs, 4600.0, tol: 0.1, "Pause snaps to exact player position")
        engine.tick(nowSec: 23.0)
        expectApprox(engine.renderedMs, 4600.0, tol: 0.1, "Paused clock does not drift forward")
        expect(engine.renderFrame(nowSec: 23.0).isPaused, "Paused flag reflected in render frame")

        // Scrubbing backward while paused rewinds word progress accurately
        engine.apply(DesktopSnapshot(title: "夜航", artist: "林海", playing: false, positionMs: 3250, lines: lines), nowSec: 24.0)
        let fBack = engine.renderFrame(nowSec: 24.0)
        expectApprox(fBack.activeWordProgresses[0], 0.5, "Backward scrub rewinds word 0 to 50%")
        expectApprox(fBack.activeWordProgresses[1], 0.0, "Backward scrub clears word 1")

        // Forward seek while playing (> 55ms) snaps immediately to target line with zero lingering transition
        engine.apply(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 7500, lines: lines), nowSec: 25.0)
        let fSeek = engine.renderFrame(nowSec: 25.0)
        expect(fSeek.stage == .lyric(lineIndex: 1), "Forward seek immediately aligns to line 1")
        expect(fSeek.outgoingLine == nil && fSeek.transitionProgress == 1.0, "Seek skips sluggish line transition")
    }

    private func testTrackChangeImmediateAlignment() {
        let engine = DesktopLyricsEngine()
        let trackA = makeChineseSampleLines()
        let trackB = [makeEnglishMultilineSample()]

        // Start Track A and trigger a line transition into line 1
        engine.apply(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 6500, lines: trackA), nowSec: 30.0)
        engine.tick(nowSec: 30.15) // crosses 6600ms -> mid line-transition
        let midTransition = engine.renderFrame(nowSec: 30.15)
        expect(midTransition.outgoingLine != nil && midTransition.transitionProgress < 1.0, "Mid-transition active on Track A")

        // Immediately switch to Track B at 2500ms
        let changed = engine.apply(DesktopSnapshot(title: "Summer Light", artist: "Sol", playing: true, positionMs: 2500, lines: trackB), nowSec: 30.16)
        expect(changed, "Track change detected")
        let fB = engine.renderFrame(nowSec: 30.16)
        expect(fB.activeLine?.text == trackB[0].text, "Track B active line aligned immediately")
        expect(fB.outgoingLine == nil && fB.transitionProgress == 1.0, "Track change cancels Track A's in-flight transition")
        expectApprox(fB.positionMs, 2500.0, tol: 0.1, "Track change snaps clock directly to Track B positionMs")
    }

    private func testLineSwitchingTransitionAndReduceMotion() {
        let engine = DesktopLyricsEngine()
        let lines = makeChineseSampleLines()

        // Normal motion: crossing from line 0 -> line 1 animates over 0.26s
        engine.apply(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 6550, lines: lines), nowSec: 40.0)
        engine.tick(nowSec: 40.10) // 6650ms -> enters line 1, transitionStart = 40.10
        let fStart = engine.renderFrame(nowSec: 40.10)
        expect(fStart.stage == .lyric(lineIndex: 1), "Switched to line 1")
        expect(fStart.outgoingLine?.index == 0, "Outgoing line 0 preserved during transition")
        expectApprox(fStart.transitionProgress, 0.0, tol: 0.02, "Transition starts at 0")

        engine.tick(nowSec: 40.23) // halfway through 0.26s transition
        let fMid = engine.renderFrame(nowSec: 40.23)
        expectApprox(fMid.transitionProgress, 0.5, tol: 0.05, "Transition reaches ~50% halfway")

        engine.tick(nowSec: 40.40) // past 0.26s
        let fDone = engine.renderFrame(nowSec: 40.40)
        expect(fDone.transitionProgress == 1.0 && fDone.outgoingLine == nil, "Transition completes cleanly")

        // Reduce Motion: whole-word snap at startMs + instant line switching
        engine.setReducedMotion(true, nowSec: 41.0)
        engine.apply(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 3600, lines: lines), nowSec: 41.0)
        let fRM = engine.renderFrame(nowSec: 41.0)
        expectApprox(fRM.activeWordProgresses[1], 1.0, "Reduce Motion lights entire active word immediately at startMs")
        expectApprox(fRM.activeWordProgresses[2], 0.0, "Reduce Motion keeps upcoming words unlit before startMs")

        engine.apply(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 6550, lines: lines), nowSec: 42.0)
        engine.tick(nowSec: 42.10) // crosses 6600ms
        let fRMNext = engine.renderFrame(nowSec: 42.10)
        expect(fRMNext.transitionProgress == 1.0 && fRMNext.outgoingLine == nil, "Reduce Motion switches lines without slide transition")
    }

    private func testEmptyContentIntroInterludeOutro() {
        let engine = DesktopLyricsEngine()
        let lines = makeChineseSampleLines()

        // Empty snapshot -> hidden
        engine.apply(DesktopSnapshot(title: "", artist: "", playing: false, positionMs: 0, lines: []), nowSec: 50.0)
        expect(engine.activeStage == .hidden, "Completely empty snapshot stays hidden")

        // Track with no lyrics -> hidden (zero clutter for instrumentals without lyrics)
        engine.apply(DesktopSnapshot(title: "Nocturne", artist: "Chopin", playing: true, positionMs: 5000, lines: []), nowSec: 51.0)
        expect(engine.activeStage == .hidden, "Track with empty lines stays hidden")

        // Intro before first lyric (positionMs 1000 < 3000) -> intro header
        engine.apply(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 1000, lines: lines), nowSec: 52.0)
        expect(engine.activeStage == .intro(title: "夜航", artist: "林海"), "Before first lyric enters calm intro stage")

        // Interlude gap between line 1 (end 9800) and line 2 (start 14000) -> at 11500ms enters interlude
        engine.apply(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 11500, lines: lines), nowSec: 53.0)
        expect(engine.activeStage == .interlude(title: "夜航", artist: "林海", nextLineIndex: 2), "Long gap enters interlude stage")

        // Outro past last line end (17500 + 3200 = 20700) -> at 21500ms hides cleanly
        engine.apply(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 21500, lines: lines), nowSec: 54.0)
        expect(engine.activeStage == .hidden, "Outro past hold window hides cleanly")
    }

    private func testAdaptiveRefreshTiersAndLowPower() {
        let engine = DesktopLyricsEngine()
        let lines = makeChineseSampleLines()

        // Empty -> stopped (0 Hz)
        expect(engine.recommendedRefreshTier() == .stopped, "Empty engine stops timer")

        // Playing inside active word sweep -> activeSweep (60Hz / 30Hz low power)
        engine.apply(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 3700, lines: lines), nowSec: 60.0)
        expect(engine.recommendedRefreshTier() == .activeSweep, "Active word sweep uses 60Hz tier")
        expectApprox(DesktopRefreshTier.activeSweep.interval(lowPowerMode: false) ?? 0, 1.0 / 60.0, tol: 0.001, "Normal activeSweep = 60Hz")
        expectApprox(DesktopRefreshTier.activeSweep.interval(lowPowerMode: true) ?? 0, 1.0 / 30.0, tol: 0.001, "Low Power Mode caps activeSweep at 30Hz")

        // Playing in word gap > 85ms away from next word -> drops to lineHold (12Hz)
        engine.apply(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 4200, lines: lines), nowSec: 61.0)
        expect(engine.recommendedRefreshTier() == .lineHold, "Word gap drops refresh tier to lineHold")

        // Playing line-level lyric without word timing -> lineHold
        engine.apply(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 15000, lines: lines), nowSec: 62.0)
        expect(engine.recommendedRefreshTier() == .lineHold, "Line-level lyric uses low-frequency lineHold")

        // Reduce Motion during word-timed lyric -> drops out of 60Hz to lineHold
        engine.setReducedMotion(true, nowSec: 63.0)
        engine.apply(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 3700, lines: lines), nowSec: 63.0)
        expect(engine.recommendedRefreshTier() == .lineHold, "Reduce Motion avoids 60Hz sweep tier")

        // Paused -> stopped (0 Hz)
        engine.apply(DesktopSnapshot(title: "夜航", artist: "林海", playing: false, positionMs: 3700, lines: lines), nowSec: 64.0)
        expect(engine.recommendedRefreshTier() == .stopped, "Paused state stops timer completely")
    }

    private func testClickThroughDragAndScreenClamping() {
        let grip = CGRect(x: 344, y: 4, width: 72, height: 18)
        let capsule = CGRect(x: 130, y: 28, width: 500, height: 84)

        // Mouse outside -> hidden grip, click-through
        let outside = DesktopPanelGeometry.evaluateInteraction(
            mouseInView: nil,
            optionKeyDown: false,
            isDragging: false,
            gripRect: grip,
            capsuleRect: capsule
        )
        expect(outside.ignoresMouseEvents && !outside.showGripPill && !outside.isDragReady, "Outside hover is click-through with no grip")

        // Mouse over lyrics text body (no Option) -> reveals grip pill subtly, STILL click-through!
        let overBody = DesktopPanelGeometry.evaluateInteraction(
            mouseInView: CGPoint(x: 380, y: 70),
            optionKeyDown: false,
            isDragging: false,
            gripRect: grip,
            capsuleRect: capsule
        )
        expect(overBody.showGripPill && overBody.ignoresMouseEvents && !overBody.isDragReady, "Hovering lyrics body keeps normal clicks passing through")

        // Mouse over top grip pill -> drag ready, captures click for drag
        let overGrip = DesktopPanelGeometry.evaluateInteraction(
            mouseInView: CGPoint(x: 380, y: 12),
            optionKeyDown: false,
            isDragging: false,
            gripRect: grip,
            capsuleRect: capsule
        )
        expect(overGrip.isDragReady && !overGrip.ignoresMouseEvents, "Hovering top grip pill activates dragging")

        // Option held while over lyrics body -> drag ready anywhere on capsule
        let optionHover = DesktopPanelGeometry.evaluateInteraction(
            mouseInView: CGPoint(x: 380, y: 70),
            optionKeyDown: true,
            isDragging: false,
            gripRect: grip,
            capsuleRect: capsule
        )
        expect(optionHover.isDragReady && !optionHover.ignoresMouseEvents, "Option+hover over capsule enables drag anywhere")

        // Multi-screen clamping keeps panel safely inside nearest visible screen frame
        let screens = [
            CGRect(x: 0, y: 0, width: 1440, height: 875),
            CGRect(x: 1440, y: 0, width: 1920, height: 1055),
        ]
        let panelSize = CGSize(width: 760, height: 158)
        let clampedLeft = DesktopPanelGeometry.clampOrigin(CGPoint(x: -500, y: -200), panelSize: panelSize, visibleFrames: screens)
        expect(clampedLeft.x == 12 && clampedLeft.y == 12, "Off-screen left/bottom drag clamps safely inside primary visibleFrame")

        let clampedSecond = DesktopPanelGeometry.clampOrigin(CGPoint(x: 3200, y: 1200), panelSize: panelSize, visibleFrames: screens)
        expect(clampedSecond.x == 1440 + 1920 - 760 - 12, "Off-screen right drag on secondary display clamps to secondary screen")
        expect(clampedSecond.y == 1055 - 158 - 12, "Off-screen top drag clamps below menu bar")
    }

    private func testWindowConfigurationAndLifecycle() {
        // Verify FloatingLyricsWindow flags without EVER calling orderFront/display!
        let probeWindow = FloatingLyricsWindow(contentRect: CGRect(x: 0, y: 0, width: 760, height: 158))
        expect(!probeWindow.canBecomeKey && !probeWindow.canBecomeMain, "FloatingLyricsWindow never steals keyboard/main focus")
        expect(probeWindow.styleMask.contains(.nonactivatingPanel), "Panel uses .nonactivatingPanel style mask")
        expect(probeWindow.level == .floating, "Panel floats at .floating window level")
        expect(probeWindow.ignoresMouseEvents, "Panel starts click-through")
        expect(probeWindow.collectionBehavior.contains(.canJoinAllSpaces), "Panel joins all desktop spaces")
        expect(!probeWindow.isVisible, "Probe window was never shown on screen")
        probeWindow.close()

        // Verify headless DesktopLyricsPanel lifecycle
        let panel = DesktopLyricsPanel(headless: true)
        expect(!panel.isCurrentlyVisible, "Panel starts hidden before any content")
        panel.update(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 3700, lines: makeChineseSampleLines()), nowSec: 100.0)
        expect(panel.isCurrentlyVisible, "Panel becomes logically visible on valid lyric snapshot")
        expect(panel.currentRefreshTier == .activeSweep, "Panel schedules activeSweep tier during word sweep")

        panel.update(DesktopSnapshot(title: "", artist: "", playing: false, positionMs: 0, lines: []), nowSec: 101.0)
        expect(!panel.isCurrentlyVisible && panel.currentRefreshTier == .stopped, "Empty snapshot hides panel and stops timer")

        panel.close()
        panel.update(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 3700, lines: makeChineseSampleLines()), nowSec: 102.0)
        expect(!panel.isCurrentlyVisible, "Updates after close() are safe no-ops")
    }

    private func testPaletteContrastRatios() {
        // Verify WCAG 2.1 contrast ratios on both Porcelain Day & Twilight Night palettes
        let daySungRatio = contrastRatio(fg: DesktopLyricsPalette.light.lyricSung, bg: DesktopLyricsPalette.light.capsuleFill)
        let dayLineRatio = contrastRatio(fg: DesktopLyricsPalette.light.lyricLineOnly, bg: DesktopLyricsPalette.light.capsuleFill)
        let dayTransRatio = contrastRatio(fg: DesktopLyricsPalette.light.translation, bg: DesktopLyricsPalette.light.capsuleFill)

        let nightSungRatio = contrastRatio(fg: DesktopLyricsPalette.dark.lyricSung, bg: DesktopLyricsPalette.dark.capsuleFill)
        let nightLineRatio = contrastRatio(fg: DesktopLyricsPalette.dark.lyricLineOnly, bg: DesktopLyricsPalette.dark.capsuleFill)
        let nightTransRatio = contrastRatio(fg: DesktopLyricsPalette.dark.translation, bg: DesktopLyricsPalette.dark.capsuleFill)

        print(String(format: "Contrast (WCAG): Day [sung=%.2f:1, line=%.2f:1, trans=%.2f:1] | Night [sung=%.2f:1, line=%.2f:1, trans=%.2f:1]",
                     daySungRatio, dayLineRatio, dayTransRatio, nightSungRatio, nightLineRatio, nightTransRatio))

        expect(daySungRatio >= 5.5, "Day sung lyric contrast >= 5.5:1")
        expect(dayLineRatio >= 10.0, "Day line-only lyric contrast >= 10:1")
        expect(dayTransRatio >= 5.5, "Day translation contrast >= 5.5:1")
        expect(nightSungRatio >= 10.0, "Night sung lyric contrast >= 10:1")
        expect(nightLineRatio >= 12.0, "Night line-only lyric contrast >= 12:1")
        expect(nightTransRatio >= 7.0, "Night translation contrast >= 7:1")
    }

    // MARK: B. Offscreen Visual Rendering & Pixel Verification Suite

    private func testOffscreenVisualRenderingSuite() {
        let lines = makeChineseSampleLines()
        let englishLines = [makeEnglishMultilineSample()]
        var cards: [(label: String, isDarkBackdrop: Bool, bitmap: NSBitmapImageRep)] = []

        // 1. Day Mode — CJK + translation, mid-word sweep (~45% into "晚霞")
        do {
            let panel = DesktopLyricsPanel(headless: true, reduceMotionOverride: false, appearanceMode: .light)
            panel.update(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 4650, lines: lines), nowSec: 1.0)
            let rep = renderAndSave(panel, filename: "01-day-word-sweep.png", backdrop: .light)
            expect(rep != nil, "Rendered 01-day-word-sweep.png")
            if let rep {
                let raw = panel.canvasView.renderOffscreenBitmap(scale: 2.0)!
                let centerLum = sampleCapsuleLuminance(raw)
                expect(centerLum > 0.80, "Day capsule surface is airy bright porcelain (lum=\(centerLum))")
                cards.append(("01 · Porcelain Day · 逐词连续扫亮 + 译文", false, rep))
            }
            panel.close()
        }

        // 2. Night Mode — CJK + translation, mid-word sweep (~45% into "晚霞")
        do {
            let panel = DesktopLyricsPanel(headless: true, reduceMotionOverride: false, appearanceMode: .dark)
            panel.update(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 4650, lines: lines), nowSec: 1.0)
            let rep = renderAndSave(panel, filename: "02-night-word-sweep.png", backdrop: .dark)
            expect(rep != nil, "Rendered 02-night-word-sweep.png")
            if let rep {
                let raw = panel.canvasView.renderOffscreenBitmap(scale: 2.0)!
                let centerLum = sampleCapsuleLuminance(raw)
                expect(centerLum < 0.22, "Night capsule surface is calm dark twilight (lum=\(centerLum))")
                cards.append(("02 · Twilight Night · 逐词连续扫亮 + 译文", true, rep))
            }
            panel.close()
        }

        // 2b. Verify monotonic sweep pixel progression (0% < 40% < 80% < 100%)
        do {
            let panel = DesktopLyricsPanel(headless: true, reduceMotionOverride: false, appearanceMode: .dark)
            let stamps = [3000, 3900, 5200, 6200]
            var seafoamCounts: [Int] = []
            for ms in stamps {
                panel.update(DesktopSnapshot(title: "夜航", artist: "林海", playing: false, positionMs: ms, lines: lines), nowSec: 2.0)
                if let raw = panel.canvasView.renderOffscreenBitmap(scale: 2.0) {
                    seafoamCounts.append(countSeafoamHighlightPixels(raw))
                }
            }
            expect(seafoamCounts.count == 4 && seafoamCounts[0] < seafoamCounts[1] && seafoamCounts[1] < seafoamCounts[2] && seafoamCounts[2] < seafoamCounts[3],
                   "Word sweep highlight pixels increase monotonically across timeline: \(seafoamCounts)")
            panel.close()
        }

        // 3. Day Mode — Multi-line English wrapping + sweep across 2nd visual line
        do {
            let panel = DesktopLyricsPanel(headless: true, reduceMotionOverride: false, appearanceMode: .light)
            panel.update(DesktopSnapshot(title: "Summer Light", artist: "Sol", playing: true, positionMs: 4920, lines: englishLines), nowSec: 1.0)
            if let rep = renderAndSave(panel, filename: "03-day-english-multiline.png", backdrop: .light) {
                cards.append(("03 · Day · 英文多行折行连续扫亮 + 译文", false, rep))
            }
            panel.close()
        }

        // 4. Night Mode — Mid line-switching transition (staggered crisp handoff)
        do {
            let panel = DesktopLyricsPanel(headless: true, reduceMotionOverride: false, appearanceMode: .dark)
            panel.update(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 6560, lines: lines), nowSec: 10.0)
            panel.advanceForTesting(nowSec: 10.06) // enters line 1 at 6620ms
            panel.advanceForTesting(nowSec: 10.145) // ~33% into 0.26s staggered glide
            if let rep = renderAndSave(panel, filename: "04-night-line-transition.png", backdrop: .dark) {
                cards.append(("04 · Night · 行切换上移淡出与滑入过渡", true, rep))
            }
            panel.close()
        }

        // 5. Night Mode — Paused state with crisp pause indicator & frozen word sweep
        do {
            let panel = DesktopLyricsPanel(headless: true, reduceMotionOverride: false, appearanceMode: .dark)
            panel.update(DesktopSnapshot(title: "夜航", artist: "林海", playing: false, positionMs: 7900, lines: lines), nowSec: 1.0)
            if let rep = renderAndSave(panel, filename: "05-night-paused.png", backdrop: .dark) {
                cards.append(("05 · Night · 暂停冻结状态与状态角标", true, rep))
            }
            panel.close()
        }

        // 6. Day Mode — Reduce Motion (whole-word snap, verified identical to word-end!)
        do {
            let panel = DesktopLyricsPanel(headless: true, reduceMotionOverride: true, appearanceMode: .light)
            panel.update(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 4400, lines: lines), nowSec: 1.0)
            let midRaw = panel.canvasView.renderOffscreenBitmap(scale: 2.0)!
            let rep = renderAndSave(panel, filename: "06-day-reduce-motion.png", backdrop: .light)

            panel.update(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 4990, lines: lines), nowSec: 1.5)
            let endRaw = panel.canvasView.renderOffscreenBitmap(scale: 2.0)!
            let diffPixels = countDifferentPixels(midRaw, endRaw)
            expect(diffPixels == 0, "Reduce Motion renders identical whole-word pixels across word duration (diff=\(diffPixels))")
            if let rep {
                cards.append(("06 · Day · 减少动态（词起点整词点亮）", false, rep))
            }
            panel.close()
        }

        // 7. Night Mode — Line-level fallback (no word timings, crisp luminous ink)
        do {
            let panel = DesktopLyricsPanel(headless: true, reduceMotionOverride: false, appearanceMode: .dark)
            panel.update(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 15200, lines: lines), nowSec: 1.0)
            if let rep = renderAndSave(panel, filename: "07-night-line-fallback.png", backdrop: .dark) {
                cards.append(("07 · Night · 逐行降级（无词时间轴不伪造扫亮）", true, rep))
            }
            panel.close()
        }

        // 8. Day Mode — Hover / Drag-Ready grip pill visible above capsule
        do {
            let panel = DesktopLyricsPanel(headless: true, reduceMotionOverride: false, appearanceMode: .light)
            panel.update(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 5600, lines: lines), nowSec: 1.0)
            panel.setInteractionForTesting(DesktopInteractionState(
                isHoveringPanel: true,
                showGripPill: true,
                isDragReady: true,
                ignoresMouseEvents: false
            ))
            if let rep = renderAndSave(panel, filename: "08-day-hover-drag-pill.png", backdrop: .light) {
                cards.append(("08 · Day · 顶部拖动把手激活态（默认正文点击穿透）", false, rep))
            }
            panel.close()
        }

        // 9. Night Mode — Intro / Interlude header with 3 calm dots
        do {
            let panel = DesktopLyricsPanel(headless: true, reduceMotionOverride: false, appearanceMode: .dark)
            panel.update(DesktopSnapshot(title: "夜航", artist: "林海", playing: true, positionMs: 11500, lines: lines), nowSec: 1.0)
            if let rep = renderAndSave(panel, filename: "09-night-intro-interlude.png", backdrop: .dark) {
                cards.append(("09 · Night · 前奏 / 间奏轻态提示", true, rep))
            }
            panel.close()
        }

        // 10. Empty content -> strictly 0 opaque pixels!
        do {
            let panel = DesktopLyricsPanel(headless: true, reduceMotionOverride: false, appearanceMode: .dark)
            panel.update(DesktopSnapshot(title: "", artist: "", playing: false, positionMs: 0, lines: []), nowSec: 1.0)
            let raw = panel.canvasView.renderOffscreenBitmap(scale: 2.0)!
            let nonTransparent = countOpaquePixels(raw)
            expect(nonTransparent == 0, "Empty state renders zero visible pixels (got \(nonTransparent))")
            savePNG(raw, to: outputDir.appendingPathComponent("10-empty-hidden.png"))
            panel.close()
        }

        // Generate 2-column contact sheet for fast visual design inspection
        if !cards.isEmpty {
            generateContactSheet(cards: cards, to: outputDir.appendingPathComponent("00-contact-sheet.png"))
        }
    }

    // MARK: Rendering & Pixel Analysis Helpers

    private enum PreviewBackdrop {
        case light
        case dark
    }

    private func renderAndSave(_ panel: DesktopLyricsPanel, filename: String, backdrop: PreviewBackdrop) -> NSBitmapImageRep? {
        guard let rawOverlay = panel.canvasView.renderOffscreenBitmap(scale: 2.0) else { return nil }
        let composite = compositeOverDesktopBackdrop(overlay: rawOverlay, backdrop: backdrop)
        savePNG(composite, to: outputDir.appendingPathComponent(filename))
        return composite
    }

    private func compositeOverDesktopBackdrop(overlay: NSBitmapImageRep, backdrop: PreviewBackdrop) -> NSBitmapImageRep {
        let size = overlay.size
        let scale: CGFloat = 2.0
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale),
            pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        rep.size = size

        let gc = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = gc
        let ctx = gc.cgContext
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        // Realistic soft macOS desktop gradient + subtle grid to test readability & frosted translucency
        let colors: [CGColor] = backdrop == .light
            ? [
                CGColor(colorSpace: colorSpace, components: [0.85, 0.90, 0.96, 1.0])!,
                CGColor(colorSpace: colorSpace, components: [0.76, 0.85, 0.92, 1.0])!,
            ]
            : [
                CGColor(colorSpace: colorSpace, components: [0.09, 0.12, 0.18, 1.0])!,
                CGColor(colorSpace: colorSpace, components: [0.05, 0.08, 0.13, 1.0])!,
            ]
        if let grad = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: size.height), end: CGPoint(x: size.width, y: 0), options: [])
        }

        // Subtle wallpaper orb to verify translucent glass depth
        ctx.setFillColor(
            backdrop == .light
                ? NSColor(srgbRed: 0.30, green: 0.68, blue: 0.65, alpha: 0.16).cgColor
                : NSColor(srgbRed: 0.25, green: 0.65, blue: 0.62, alpha: 0.14).cgColor
        )
        ctx.fillEllipse(in: CGRect(x: size.width * 0.18, y: -30, width: 280, height: 180))

        if let cgOverlay = overlay.cgImage {
            ctx.draw(cgOverlay, in: CGRect(origin: .zero, size: size))
        }

        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    private func generateContactSheet(cards: [(label: String, isDarkBackdrop: Bool, bitmap: NSBitmapImageRep)], to url: URL) {
        let cols = 2
        let rows = (cards.count + cols - 1) / cols
        let cardW: CGFloat = 760
        let cardH: CGFloat = 158
        let labelH: CGFloat = 28
        let gap: CGFloat = 20
        let pad: CGFloat = 24

        let totalW = pad * 2 + CGFloat(cols) * cardW + CGFloat(cols - 1) * gap
        let totalH = pad * 2 + CGFloat(rows) * (cardH + labelH) + CGFloat(rows - 1) * gap

        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(totalW),
            pixelsHigh: Int(totalH),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        rep.size = CGSize(width: totalW, height: totalH)

        let gc = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = gc
        let ctx = gc.cgContext

        ctx.setFillColor(NSColor(srgbRed: 0.11, green: 0.13, blue: 0.16, alpha: 1.0).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: totalW, height: totalH))

        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor(srgbRed: 0.88, green: 0.92, blue: 0.96, alpha: 0.95),
        ]

        for (index, card) in cards.enumerated() {
            let col = index % cols
            let row = index / cols
            let x = pad + CGFloat(col) * (cardW + gap)
            let topY = totalH - pad - CGFloat(row) * (cardH + labelH + gap)
            let imgY = topY - labelH - cardH

            (card.label as NSString).draw(at: CGPoint(x: x + 2, y: topY - 22), withAttributes: labelAttrs)
            if let cg = card.bitmap.cgImage {
                let rect = CGRect(x: x, y: imgY, width: cardW, height: cardH)
                ctx.saveGState()
                let clip = CGPath(roundedRect: rect, cornerWidth: 10, cornerHeight: 10, transform: nil)
                ctx.addPath(clip)
                ctx.clip()
                ctx.draw(cg, in: rect)
                ctx.restoreGState()
            }
        }

        NSGraphicsContext.restoreGraphicsState()
        savePNG(rep, to: url)
    }

    private func savePNG(_ rep: NSBitmapImageRep, to url: URL) {
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: url)
        }
    }

    private func sampleCapsuleLuminance(_ rep: NSBitmapImageRep) -> Double {
        // Sample inside capsule background near upper-left interior away from text center
        let px = rep.pixelsWide / 2 - 140
        let py = Int(Double(rep.pixelsHigh) * 0.27)
        guard let color = rep.colorAt(x: max(0, px), y: max(0, py))?.usingColorSpace(.sRGB) else { return 0 }
        return relativeLuminance(color)
    }

    private func countSeafoamHighlightPixels(_ rep: NSBitmapImageRep) -> Int {
        var count = 0
        for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if c.alphaComponent > 0.7 && c.greenComponent > 0.65 && c.blueComponent > 0.58 && (c.greenComponent - c.redComponent) > 0.25 {
                    count += 1
                }
            }
        }
        return count
    }

    private func countOpaquePixels(_ rep: NSBitmapImageRep) -> Int {
        var count = 0
        for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
                if let c = rep.colorAt(x: x, y: y), c.alphaComponent > 0.01 {
                    count += 1
                }
            }
        }
        return count
    }

    private func countDifferentPixels(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> Int {
        let w = min(a.pixelsWide, b.pixelsWide)
        let h = min(a.pixelsHigh, b.pixelsHigh)
        var diff = 0
        for y in stride(from: 0, to: h, by: 2) {
            for x in stride(from: 0, to: w, by: 2) {
                guard let ca = a.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                      let cb = b.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let delta = abs(ca.redComponent - cb.redComponent)
                    + abs(ca.greenComponent - cb.greenComponent)
                    + abs(ca.blueComponent - cb.blueComponent)
                    + abs(ca.alphaComponent - cb.alphaComponent)
                if delta > 0.02 {
                    diff += 1
                }
            }
        }
        return diff
    }

    private func relativeLuminance(_ color: NSColor) -> Double {
        let c = color.usingColorSpace(.sRGB) ?? color
        func linear(_ v: CGFloat) -> Double {
            let x = Double(v)
            return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
    }

    private func contrastRatio(fg: NSColor, bg: NSColor) -> Double {
        let l1 = relativeLuminance(fg)
        let l2 = relativeLuminance(bg)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }
}

@main
struct DesktopLyricsVisualTestMain {
    @MainActor
    static func main() {
        let outDir = URL(fileURLWithPath: "/tmp/xl-desktop-lyrics-visual-tests", isDirectory: true)
        let runner = TestRunner(outputDir: outDir)
        let code = runner.runAll()
        exit(code)
    }
}
