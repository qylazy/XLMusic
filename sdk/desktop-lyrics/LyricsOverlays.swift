import AppKit
import SwiftUI

private extension Color {
    init(rgb: Int) {
        self.init(red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }
}

// Default rhythm bars from Lyrics Desktop's IslandPlaybackIndicatorMotion.
private enum Rhythm {
    static func barHeights(time: Double) -> [Double] {
        let phase = cycle(time, period: 1.25)
        let offsets = [0.45, 0.12, 0.70, 0.28, 0.54]
        let peaks = [12.0, 18.0, 21.0, 17.0, 12.0]
        return zip(offsets, peaks).map { offset, peak in
            keyframes(phase: (phase + offset).truncatingRemainder(dividingBy: 1),
                      stops: [(0, 5), (0.45, peak), (0.70, 9), (1, 5)])
        }
    }
    private static func cycle(_ time: Double, period: Double) -> Double {
        guard time.isFinite else { return 0 }
        return max(0, time).truncatingRemainder(dividingBy: period) / period
    }

    private static func keyframes(phase: Double, stops: [(Double, Double)]) -> Double {
        for index in 1..<stops.count {
            let (start, from) = stops[index - 1]
            let (end, to) = stops[index]
            if phase <= end {
                let progress = bezier((phase - start) / (end - start), x1: 0.42, y1: 0, x2: 0.58, y2: 1)
                return from + (to - from) * progress
            }
        }
        return stops.last!.1
    }

    // Solve the x component before evaluating y, preserving CSS keyframe easing.
    private static func bezier(_ progress: Double, x1: Double, y1: Double, x2: Double, y2: Double) -> Double {
        if progress <= 0 { return 0 }
        if progress >= 1 { return 1 }
        func component(_ t: Double, _ p1: Double, _ p2: Double) -> Double {
            let inverse = 1 - t
            return 3 * inverse * inverse * t * p1 + 3 * inverse * t * t * p2 + t * t * t
        }
        var low = 0.0, high = 1.0
        for _ in 0..<22 {
            let middle = (low + high) / 2
            if component(middle, x1, x2) < progress { low = middle } else { high = middle }
        }
        return component((low + high) / 2, y1, y2)
    }
}

enum CompactLyricScroll {
    static func offset(textWidth: CGFloat, viewportWidth: CGFloat, progress: Double) -> CGFloat {
        guard textWidth.isFinite, viewportWidth.isFinite, progress.isFinite else { return 0 }
        let overflow = max(0, textWidth - max(0, viewportWidth))
        // Leave a short reading pause at each end, without looping or timers.
        let travel = min(1, max(0, (progress - 0.10) / 0.80))
        return overflow * travel
    }

    static func fallbackProgress(textWidth: CGFloat, viewportWidth: CGFloat, elapsed: Double) -> Double {
        guard elapsed.isFinite, textWidth.isFinite, viewportWidth.isFinite else { return 0 }
        let travelDuration = max(2, Double(max(0, textWidth - viewportWidth)) / 28)
        return min(1, max(0, elapsed / (travelDuration + 1.2)))
    }
}

// Lyrics Desktop's exactCharacterProgress and LyricCharacterHighlight, without
// jump effects. Interpolate the clock so gaps between words stay stationary.
extension DesktopLine {
    func fraction(at position: Double) -> Double {
        let total = words.reduce(0) { $0 + $1.text.count }
        guard total > 0 else {
            return min(1, max(0, (position - Double(startMs)) / Double(max(1, endMs - startMs))))
        }
        var consumed = 0.0
        for word in words {
            guard position > Double(word.startMs) else { break }
            let elapsed = position - Double(word.startMs)
            consumed += Double(word.text.count) * min(1, elapsed / Double(max(1, word.endMs - word.startMs)))
        }
        return consumed / Double(total)
    }
}

private struct SweepingLyric: View, Animatable {
    let line: DesktopLine
    let current: Color
    let pendingOpacity: Double
    var position: Double
    var animatableData: Double {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        let value = line.fraction(at: position) * Double(line.text.count)
        let index = line.text.index(line.text.startIndex, offsetBy: Int(value))
        let done = Text(String(line.text[..<index])).foregroundColor(current)
        if index == line.text.endIndex {
            done
        } else {
            let pending = current.opacity(pendingOpacity)
            let tail = Text(String(line.text[line.text.index(after: index)...])).foregroundColor(pending)
            let glyph = fragment(line.text[index], fraction: value - floor(value), pending: pending)
            Text("\(done)\(glyph)\(tail)")
        }
    }

    private func fragment(_ character: Character, fraction: Double, pending: Color) -> Text {
        let text = Text(String(character))
        if fraction <= 0 { return text.foregroundColor(pending) }
        if #available(macOS 14, *) {
            return text.foregroundStyle(LinearGradient(stops: [
                .init(color: current, location: max(0, fraction - 0.018)),
                .init(color: pending, location: min(1, fraction + 0.018))
            ], startPoint: .leading, endPoint: .trailing))
        }
        return text.foregroundColor(current.opacity(pendingOpacity + fraction * (1 - pendingOpacity)))
    }
}

// The window and its contents use the same expansion coordinate. This keeps
// artwork, current line, elapsed time and track on screen when hover reverses.
struct IslandLayout {
    static let pendingOpacity = 0.56
    let notch: CGFloat
    let bilingual: Bool
    var compactHeight: CGFloat { notch > 0 ? 34 : 40 }
    var fullHeight: CGFloat { bilingual ? 236 : 200 }
    var inset: CGFloat { notch > 0 ? 30 : 16 }
    var mainHeight: CGFloat { fullHeight - 56 }
    func phase(height: CGFloat) -> CGFloat {
        min(1, max(0, (height - notch - compactHeight) / (fullHeight - compactHeight)))
    }
    func size(gap: CGFloat, phase: CGFloat) -> CGSize {
        let width: CGFloat = notch > 0 ? max(390, gap + 208) : 370
        return CGSize(width: width + (520 - width) * phase,
                      height: notch + compactHeight + (fullHeight - compactHeight) * phase)
    }
    static func smooth(_ value: CGFloat) -> CGFloat {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }
}

private struct IslandMetadata: View {
    let text: String
    let title: Bool
    let playing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var start = State(initialValue: Date())

    var body: some View {
        let size: CGFloat = title ? 13 : 10
        let font = NSFont.systemFont(ofSize: size, weight: title ? .semibold : .regular)
        let width = ceil((text as NSString).size(withAttributes: [.font: font]).width) + 2
        let overflow = max(0, width - 160)
        let active = !reduceMotion && playing && overflow > 1
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !active)) { tick in
            let travel = max(2, overflow / 26)
            let leg = travel + 1.4
            let time = max(0, tick.date.timeIntervalSince(start.wrappedValue)).truncatingRemainder(dividingBy: 2 * leg)
            let phase = IslandLayout.smooth(((time < leg ? time : time - leg) - 1.4) / travel)
            Text(text).font(Font(font)).lineLimit(1).fixedSize()
                .offset(x: active ? -overflow * (time < leg ? phase : 1 - phase) : 0)
                .frame(width: 160, alignment: overflow > 0 ? .leading : .center)
                .clipped().opacity(title ? 0.94 : 0.5)
        }
    }
}

private struct IslandButton: View {
    let symbol: String
    let title: String
    let primary: Bool
    let action: () -> Void
    private var hoverState = State(initialValue: false)
    private var hovering: Bool { hoverState.wrappedValue }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(.white.opacity(primary ? (hovering ? 0.16 : 0.09) : (hovering ? 0.07 : 0)))
                Image(systemName: symbol).font(.system(size: primary ? 18 : 15, weight: .semibold))
                    .opacity(primary ? 0.95 : 0.76).offset(x: symbol == "play.fill" ? 1 : 0)
            }.frame(width: primary ? 44 : 34, height: primary ? 44 : 34).contentShape(Circle())
        }.buttonStyle(.plain).help(title).accessibilityLabel(title)
            .onHover { hoverState.wrappedValue = $0 }
            .scaleEffect(hovering && !reduceMotion ? 1.04 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: hovering)
    }
}

struct LyricsContent: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let song: DesktopSnapshot
    let options: DesktopOptions
    let duration: Int
    let island: Bool
    let notch: CGFloat
    let cover: NSImage?
    var send: (IslandCommand) -> Void = { _ in }
    var pinned = false
    var openIsland: () -> Void = {}
    var togglePin: () -> Void = {}
    var collapse: () -> Void = {}
    var bilingual = false
    var layout: IslandLayout { IslandLayout(notch: notch, bilingual: bilingual) }
    @GestureState private var scrub: CGFloat? = nil

    private var index: Int {
        guard song.lines.last?.endMs != 0 else { return 0 }
        return song.lines.lastIndex(where: { $0.startMs <= song.positionMs }) ?? -1
    }

    private func line(_ i: Int) -> String {
        song.lines.indices.contains(i) ? song.lines[i].text : ""
    }

    private var metadata: String {
        [song.title, song.artist].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func artwork(_ side: CGFloat) -> some View {
        ZStack {
            if let cover {
                Image(nsImage: cover).resizable().scaledToFill()
            } else {
                Color(white: 0.16)
                Image(systemName: "music.note").font(.system(size: side * 0.44))
            }
        }.frame(width: side, height: side).clipShape(RoundedRectangle(cornerRadius: side * 0.2))
    }

    private var indicator: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || !song.playing)) { tick in
            Canvas { context, _ in
                let gradient = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [Color(rgb: 0x73D6FA), Color(rgb: 0xAB8BFF)]),
                    startPoint: CGPoint(x: 12, y: 1.5), endPoint: CGPoint(x: 12, y: 22.5))
                let time = song.playing && !reduceMotion ? tick.date.timeIntervalSinceReferenceDate : 0
                for (index, height) in Rhythm.barHeights(time: time).enumerated() {
                    let rect = CGRect(x: 0.5 + Double(index) * 5.1, y: (24 - height) / 2, width: 2.6, height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1.3), with: gradient)
                }
            }
        }.frame(width: 24, height: 24).opacity(song.playing ? 1 : 0.55)
    }

    private func timeLabel(_ milliseconds: Int, size: CGFloat, phase: CGFloat = 1, total: Bool = false) -> some View {
        let seconds = max(0, milliseconds) / 1000
        let label = seconds >= 3600
            ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            : String(format: "%d:%02d", seconds / 60, seconds % 60)
        let text = total && duration <= 0 ? "--:--" : label
        let width = min(44, ceil((text as NSString).size(withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium)
        ]).width))
        return Text(text)
            .font(.system(size: size, weight: .medium, design: .rounded)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.75).frame(width: 44)
            .offset(x: (22 - width / 2) * (total ? 1 : 1 - 2 * phase))
            .opacity(0.68)
    }

    private func control(_ symbol: String, _ title: String, _ command: IslandCommand, primary: Bool = false) -> some View {
        IslandButton(symbol: symbol, title: title, primary: primary) { send(command) }
    }

    private var transport: some View {
        HStack(spacing: 28) {
            control("backward.end.fill", "上一首", .previous)
            control(song.playing ? "pause.fill" : "play.fill", song.playing ? "暂停" : "播放", .toggle, primary: true)
            control("forward.end.fill", "下一首", .next)
        }
    }

    private func seekBar(phase: CGFloat) -> some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let ratio = scrub ?? (duration > 0 ? min(1, max(0, CGFloat(song.positionMs) / CGFloat(duration))) : 0)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.2 * phase)).frame(height: 2 + phase)
                Capsule().fill(LinearGradient(colors: [Color(rgb: 0x42DBFA), Color(rgb: 0xAD6EFA)],
                                              startPoint: .leading, endPoint: .trailing))
                    .overlay(Capsule().fill(.white.opacity(phase * 0.90)))
                    .frame(width: width * ratio, height: 2 + phase)
                let diameter: CGFloat = scrub == nil ? 9 : 11
                Circle().fill(.white).frame(width: diameter, height: diameter)
                    .offset(x: (width - diameter) * ratio).opacity(phase)
            }.frame(width: width, height: 18, alignment: .leading).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($scrub) { event, state, _ in state = min(1, max(0, event.location.x / width)) }
                    .onEnded { event in
                        let fraction = min(1, max(0, event.location.x / width))
                        send(.seek(Int((fraction * CGFloat(duration)).rounded())))
                    })
        }.frame(height: 18).allowsHitTesting(phase == 1 && duration > 0)
            .accessibilityElement(children: .ignore).accessibilityLabel("播放进度")
            .accessibilityValue(duration > 0 ? "\(Int(100 * Double(song.positionMs) / Double(duration)))%" : "--")
    }

    private func scrolling(_ text: String, at i: Int, phase: CGFloat) -> some View {
        GeometryReader { geo in
            let base: CGFloat = 14 + phase * 6
            let font = NSFont.systemFont(ofSize: base, weight: .medium)
            let measured = max(1, ceil((text as NSString).size(withAttributes: [.font: font]).width))
            let fit = max(0.58, min(1, (geo.size.width - 8) / measured))
            let scale = 1 + phase * (fit - 1)
            let size = base * scale
            let width = ceil(measured * scale) + 6
            let line = song.lines.indices.contains(i) ? song.lines[i] : nil
            let elapsed = Double(song.positionMs - (line?.startMs ?? 0))
            let length = (line?.endMs ?? 0) - (line?.startMs ?? 0)
            let progress = length > 0 ? elapsed / Double(length) :
                CompactLyricScroll.fallbackProgress(textWidth: width, viewportWidth: geo.size.width, elapsed: elapsed / 1000)
            let offset = CompactLyricScroll.offset(textWidth: width, viewportWidth: geo.size.width, progress: progress)
            highlighted(text, at: i).font(.system(size: size, weight: .medium))
                .lineLimit(1).fixedSize().padding(.horizontal, 3)
                .offset(x: -offset)
                .animation(reduceMotion ? nil : .linear(duration: 0.1), value: song.positionMs)
                .frame(width: geo.size.width, height: geo.size.height,
                       alignment: width <= geo.size.width ? .center : .leading)
                .clipped()
        }.frame(height: (14 + 6 * phase) * 1.4).id(i)
    }

    private func contextLine(_ index: Int, width: CGFloat) -> some View {
        VStack(spacing: 1) {
            Text(line(index)).font(.system(size: 15))
            if song.lines.indices.contains(index), let text = song.lines[index].translation, !text.isEmpty {
                Text(text).font(.system(size: 11))
            }
        }.lineLimit(1).minimumScaleFactor(0.58).frame(width: width).foregroundColor(.white.opacity(IslandLayout.pendingOpacity))
    }

    private func islandView(_ i: Int, _ lyric: String, _ translation: String) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let p = layout.phase(height: h)
            let attached = notch > 0
            let inset = layout.inset
            let fade = Double(IslandLayout.smooth((p - 0.45) / 0.55))
            let mix: (CGFloat, CGFloat) -> CGFloat = { $0 + ($1 - $0) * p }
            let compactY = attached ? notch / 2 : 20
            let rightX = w / 2 + 90
            let rightWidth = max(1, w - inset * 2 - 180)
            let center = notch + (layout.bilingual ? 91 : 75)
            let spacing: CGFloat = layout.bilingual ? 50 : 28
            let rail = mix(attached ? notch + 28 : 35, notch + layout.fullHeight - 24)
            let side = mix(attached ? 26 : 28, 112)
            ZStack(alignment: .topLeading) {
                artwork(side)
                    .position(x: mix(attached ? 39 : 28, inset + 80), y: mix(compactY, notch + 72))
                if p < 1 {
                    indicator.position(x: w - (attached ? 38 : 26), y: compactY)
                        .opacity(Double(1 - IslandLayout.smooth(p / 0.95)))
                }
                if p > 0 {
                    let full = layout.size(gap: 0, phase: 1)
                    let fit = min(1, w / full.width, h / full.height)
                    expandedDetails(i, translation, width: full.width - inset * 2 - 180, center: center, spacing: spacing)
                        .frame(width: full.width, height: full.height, alignment: .topLeading)
                        .scaleEffect(fit, anchor: .top)
                        .frame(width: w, height: h, alignment: .top)
                        .opacity(fade).allowsHitTesting(p == 1).accessibilityHidden(p < 1)
                }
                scrolling(lyric, at: i, phase: p)
                    .frame(width: max(1, mix(w - (attached ? 52 : 154), rightWidth)))
                    .position(x: mix(attached ? w / 2 : w / 2 - 25, rightX),
                              y: mix(attached ? notch + 14.5 : 19, center - (translation.isEmpty ? 0 : 9)))
                let clockStart = w - (attached ? 79 : 70)
                let clockTravel = IslandLayout.smooth(p / 0.82)
                timeLabel(scrub.map { Int($0 * CGFloat(duration)) } ?? song.positionMs, size: mix(11, 10), phase: p)
                    .position(x: clockStart + (inset + 22 - clockStart) * clockTravel,
                              y: rail - mix(attached ? notch / 2 + 28 : 15, 0) - 4 * sin(.pi * p))
                if p > 0 {
                    timeLabel(duration, size: 10, total: true)
                        .position(x: w - inset - 22, y: rail).opacity(fade)
                }
                let start = mix(attached ? 26 : 42, inset + 54)
                let end = mix(attached ? 26 : 18, inset + 54)
                seekBar(phase: p)
                    .frame(width: max(1, w - start - end))
                    .position(x: (w + start - end) / 2, y: rail)
            }
            .frame(width: w, height: h)
            .overlay {
                if p == 0 {
                    Button(action: openIsland) { Color.clear.contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel("展开歌词灵动岛")
                }
            }
            .foregroundColor(.white)
            .background(Color.black)
            .clipShape(IslandSurfaceShape(connected: attached, cornerRadius: mix(attached ? 17 : 20, 20)))
        }
    }

    private func expandedDetails(_ i: Int, _ translation: String, width: CGFloat,
                                 center: CGFloat, spacing: CGFloat) -> some View {
        let x = layout.inset + 180 + width / 2
        return ZStack(alignment: .topLeading) {
            VStack(spacing: 1) {
                IslandMetadata(text: song.title, title: true, playing: song.playing).id(song.title)
                IslandMetadata(text: song.artist, title: false, playing: song.playing).id(song.artist)
            }.lineLimit(1).frame(width: 160).position(x: layout.inset + 80, y: notch + 144)
                .help(metadata)
            HStack(spacing: 6) {
                Button(action: togglePin) { Image(systemName: pinned ? "pin.fill" : "pin").frame(width: 18, height: 18) }
                    .help(pinned ? "取消固定" : "固定展开")
                Button(action: collapse) { Image(systemName: "chevron.up").frame(width: 18, height: 18) }
                    .help("收起")
            }.font(.system(size: 11, weight: .medium)).buttonStyle(.plain).opacity(0.7)
                .position(x: x + width / 2 - 21, y: notch + 25)
            contextLine(i - 1, width: width).position(x: x, y: center - spacing)
            if !translation.isEmpty {
                Text(translation).font(.system(size: 11, weight: .medium)).opacity(0.72).lineLimit(1).minimumScaleFactor(0.58)
                    .frame(width: width).position(x: x, y: center + 13)
            }
            contextLine(i + 1, width: width).position(x: x, y: center + spacing)
            transport.position(x: x, y: notch + layout.mainHeight - 6)
        }
    }

    @ViewBuilder private func highlighted(_ lyric: String, at index: Int) -> some View {
        if song.showWords, song.lines.indices.contains(index),
           !song.lines[index].text.isEmpty, song.lines[index].endMs > song.lines[index].startMs {
            let line = song.lines[index]
            let position = Double(song.positionMs)
            SweepingLyric(line: line, current: island ? .white : Color(rgb: options.color),
                          pendingOpacity: island ? IslandLayout.pendingOpacity : 0.55, position: position)
                .animation(song.playing && !reduceMotion ? .linear(duration: 0.1) : nil, value: position)
                .id(line.startMs)
        } else {
            Text(lyric)
        }
    }

    private func desktopView(_ i: Int, _ lyric: String, _ translation: String) -> some View {
        let align: HorizontalAlignment = options.alignment == "left" ? .leading :
            options.alignment == "right" ? .trailing : .center
        let size = CGFloat(options.size)
        return GeometryReader { geo in
            let tall = geo.size.height > size * 5 + 62
            VStack(alignment: align, spacing: 0) {
                if options.info && !line(i).isEmpty {
                    Text(metadata).font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color(rgb: 0xAFA79C)).lineLimit(1)
                }
                Spacer(minLength: 0)
                VStack(alignment: align, spacing: size * 0.42) {
                    if tall { Text(line(i - 1)).opacity(0.58).lineLimit(1) }
                    highlighted(lyric, at: i).font(.system(size: size, weight: .semibold))
                        .foregroundColor(Color(rgb: options.color))
                        .lineLimit(tall ? 2 : 1).minimumScaleFactor(0.45).layoutPriority(1)
                    if !translation.isEmpty {
                        Text(translation).font(.system(size: size * 0.65)).lineLimit(2)
                    }
                    if tall || (translation.isEmpty && geo.size.height > size * 3 + 40) {
                        Text(line(i + 1)).lineLimit(1).opacity(0.75)
                    }
                }.font(.system(size: size * 0.78, weight: .medium))
                    .foregroundColor(Color(rgb: 0xD5CEC3))
                    .multilineTextAlignment(align == .leading ? .leading : align == .trailing ? .trailing : .center)
                    .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                    .id(i).transition(.opacity.combined(with: .offset(y: 5)))
                Spacer(minLength: 0)
            }.padding(20).frame(width: geo.size.width, height: geo.size.height,
                                 alignment: Alignment(horizontal: align, vertical: .center))
                .animation(.easeOut(duration: 0.2), value: i)
        }
        .background(Color.black.opacity(Double(options.opacity) / 100))
        .overlay(alignment: .bottomTrailing) {
            if !options.locked {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 11)).foregroundColor(.white.opacity(0.58)).padding(10)
            }
        }.clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    @ViewBuilder var body: some View {
        let i = index
        let lyric = line(i).isEmpty ? metadata : line(i)
        let translation = song.lines.indices.contains(i) ? song.lines[i].translation ?? "" : ""
        if island { islandView(i, lyric, translation) }
        else { desktopView(i, lyric, translation) }
    }
}

@MainActor
private final class OverlayInput: NSView {
    var onHover: ((Bool) -> Void)? {
        didSet {
            if oldValue == nil && onHover != nil {
                addTrackingArea(NSTrackingArea(rect: .zero,
                    options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
                    owner: self, userInfo: nil))
            }
        }
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        onHover == nil ? super.hitTest(point) : nil
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }

    private var start: (point: CGPoint, frame: CGRect, resize: Bool)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard onHover == nil, let window else { return }
        let p = event.locationInWindow
        start = (NSEvent.mouseLocation, window.frame, p.x > bounds.width - 32 && p.y < 32)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start, let window else { return }
        let dx = NSEvent.mouseLocation.x - start.point.x
        let dy = NSEvent.mouseLocation.y - start.point.y
        var frame = start.frame
        if start.resize {
            frame.size.width = max(260, frame.width + dx)
            frame.size.height = max(110, frame.height - dy)
            frame.origin.y = start.frame.maxY - frame.height
        } else {
            frame = frame.offsetBy(dx: dx, dy: dy)
        }
        window.setFrame(frame, display: true)
    }

    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        start = nil
        if let window {
            window.setFrame(LyricsOverlays.visible(window.frame, on: window.screen ?? NSScreen.main), display: true)
            UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: "XLDesktopFrame")
        }
    }
}

@MainActor
private final class LyricsHostingView: NSHostingView<LyricsContent> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
private final class Overlay {
    let window: FloatingLyricsWindow
    let content: NSHostingView<LyricsContent>
    let input = OverlayInput()

    init(_ view: LyricsContent, frame: CGRect) {
        window = FloatingLyricsWindow(contentRect: frame)
        window.isReleasedWhenClosed = false
        content = LyricsHostingView(rootView: view)
        let container = NSView(frame: CGRect(origin: .zero, size: frame.size))
        for child in [content, input] as [NSView] {
            child.frame = container.bounds
            child.autoresizingMask = [.width, .height]
            container.addSubview(child)
        }
        window.contentView = container
        if view.island { window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1) }
        window.ignoresMouseEvents = !view.island && view.options.locked
        window.setFrame(frame, display: true)
        window.orderFrontRegardless()
    }
}

@MainActor
final class LyricsOverlays: NSObject {
    private var desktop, island: Overlay?
    private var expanded = false
    private var pinned = false
    private var phase: CGFloat = 0
    private var motion: Task<Void, Never>?

    private func expand(_ target: Bool) {
        expanded = target
        motion?.cancel()
        let start = phase
        let end: CGFloat = target ? 1 : 0
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || start == end {
            phase = end
            update(latest, duration: duration)
            return
        }
        let started = ProcessInfo.processInfo.systemUptime
        let fps = max(60, NSScreen.screens.first?.maximumFramesPerSecond ?? 60)
        let interval = UInt64(1_000_000_000 / fps)
        motion = Task { [weak self] in
            while !Task.isCancelled, let self, self.island != nil {
                let elapsed = ProcessInfo.processInfo.systemUptime - started
                let t: CGFloat
                if #available(macOS 14, *) {
                    t = Spring(duration: 0.42, bounce: 0.08).value(fromValue: CGFloat.zero,
                        toValue: 1, initialVelocity: 0, time: elapsed)
                } else {
                    t = IslandLayout.smooth(elapsed / 0.42)
                }
                let done = elapsed >= 0.42 || t >= 1
                self.phase = done ? end : start + (end - start) * t
                self.resizeIsland()
                if done { return }
                try? await Task.sleep(nanoseconds: interval)
            }
        }
    }

    private var islandFrame: CGRect {
        guard let screen = NSScreen.screens.first, let layout = island?.content.rootView.layout else { return .zero }
        return frame(on: screen, layout: layout)
    }

    private func resizeIsland() {
        guard let island else { return }
        let target = islandFrame
        if !target.isEmpty && island.window.frame != target {
            island.window.setFrame(target, display: true)
        }
    }

    private func frame(on screen: NSScreen, layout: IslandLayout) -> CGRect {
        let gap = screen.frame.width - (screen.auxiliaryTopLeftArea?.width ?? 0)
            - (screen.auxiliaryTopRightArea?.width ?? 0)
        let size = layout.size(gap: gap, phase: phase)
        let menuHeight = max(0, screen.frame.maxY - screen.visibleFrame.maxY)
        let camera = screen.safeAreaInsets.top
        let inset: CGFloat = layout.notch > 0 ? 0 : camera > 0 ? max(menuHeight, camera) + 8 : menuHeight + 20
        return CGRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height - inset,
                      width: size.width, height: size.height)
    }

    private var hoverTask: Task<Void, Never>?

    private func hover(_ inside: Bool) {
        hoverTask?.cancel()
        guard !pinned, expanded != inside else { return }
        hoverTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: inside ? 160_000_000 : 650_000_000)
                // Keep the scrubber alive for drags that finish outside the panel.
                while !inside && NSEvent.pressedMouseButtons & 1 != 0 {
                    try await Task.sleep(nanoseconds: 80_000_000)
                }
            } catch { return }
            guard let self, let window = self.island?.window,
                  window.frame.contains(NSEvent.mouseLocation) == inside else { return }
            self.expand(inside)
        }
    }
    private var latest: DesktopSnapshot?
    private var duration = 0
    private var cover: NSImage?

    private let send: (IslandCommand) -> Void
    init(send: @escaping (IslandCommand) -> Void) {
        self.send = send
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    static func visible(_ frame: CGRect, on screen: NSScreen?) -> CGRect {
        guard let area = screen?.visibleFrame else { return frame }
        let w = min(area.width, max(260, frame.width))
        let h = min(area.height, max(110, frame.height))
        return CGRect(x: max(area.minX, min(frame.minX, area.maxX - w)),
                      y: max(area.minY, min(frame.minY, area.maxY - h)), width: w, height: h)
    }

    @objc private func screensChanged() {
        if let window = desktop?.window {
            window.setFrame(Self.visible(window.frame, on: window.screen ?? NSScreen.main), display: true)
        }
        update(latest, duration: duration)
    }

    func update(_ song: DesktopSnapshot?, duration: Int) {
        if song?.cover != latest?.cover {
            cover = song?.cover.flatMap { Data(base64Encoded: $0) }.flatMap { NSImage(data: $0) }
        }
        latest = song
        self.duration = duration
        if song?.appearance?.desktop != true { desktop?.window.close(); desktop = nil }
        if song?.appearance?.island != true {
            hoverTask?.cancel()
            island?.window.close()
            island = nil
            motion?.cancel()
            pinned = false
            phase = 0
            expanded = false
        }
        guard let song, let a = song.appearance, let screen = NSScreen.screens.first else { return }
        let left = screen.auxiliaryTopLeftArea
        let right = screen.auxiliaryTopRightArea
        // Lyrics Desktop defaults to a floating capsule even on a notched Mac.
        let attached = a.attachToNotch == true
        let notch = attached && left != nil && right != nil ? screen.safeAreaInsets.top : 0
        func view(_ isIsland: Bool) -> LyricsContent {
            LyricsContent(song: song, options: a, duration: duration, island: isIsland,
                          notch: notch, cover: cover, send: send, pinned: pinned,
                          openIsland: { [weak self] in
                              self?.hoverTask?.cancel()
                              self?.expand(true)
                          }, togglePin: { [weak self] in
                              guard let self else { return }
                              self.hoverTask?.cancel()
                              self.pinned.toggle()
                              self.update(self.latest, duration: self.duration)
                          }, collapse: { [weak self] in
                              self?.hoverTask?.cancel()
                              self?.pinned = false
                              self?.expand(false)
                          }, bilingual: isIsland && song.lines.contains { !($0.translation ?? "").isEmpty })
        }
        if a.desktop {
            if let desktop {
                desktop.content.rootView = view(false)
                desktop.window.ignoresMouseEvents = a.locked
            } else {
                let area = screen.visibleFrame
                let frame = UserDefaults.standard.string(forKey: "XLDesktopFrame").map(NSRectFromString)
                    ?? CGRect(x: area.maxX - 644, y: area.minY + 24, width: 620, height: 300)
                let target = NSScreen.screens.first { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) }
                desktop = Overlay(view(false), frame: Self.visible(frame, on: target ?? screen))
            }
        }
        if a.island {
            let content = view(true)
            if let island {
                island.content.rootView = content
                resizeIsland()
            } else {
                island = Overlay(content, frame: frame(on: screen, layout: content.layout))
                island?.input.onHover = { [weak self] inside in self?.hover(inside) }
            }
        }
    }
}
