import AppKit
import SwiftUI

@main
enum OverlayHarness {
    @MainActor static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        for command in [IslandCommand.previous, .toggle, .next, .seek(3421)] {
            let event = try JSONSerialization.jsonObject(with: Data(command.frame.utf8)) as! [String: Any]
            precondition(event["type"] as? String == "control")
            if case .seek(let position) = command {
                precondition(event["positionMs"] as? Int == position)
            }
        }
        let sample = DesktopLine(startMs: 0, endMs: 3000, text: "星光", translation: nil, words: [
            DesktopWord(startMs: 0, endMs: 1000, text: "星"),
            DesktopWord(startMs: 2000, endMs: 3000, text: "光")
        ])
        precondition(sample.fraction(at: 500) == 0.25)
        precondition(sample.fraction(at: 1500) == 0.5)
        precondition(sample.fraction(at: 2500) == 0.75)
        precondition(sample.fraction(at: 3000) == 1)
        let options = DesktopOptions(desktop: true, island: true, locked: false, info: true,
                                     size: 28, color: 0xf4e8d4, opacity: 72, alignment: "left")
        let legacy = #"{"desktop":false,"island":true,"locked":false,"info":true,"size":28,"color":0,"opacity":72,"alignment":"left"}"#
        let decoder = JSONDecoder()
        let defaults = try decoder.decode(DesktopOptions.self, from: Data(legacy.utf8))
        let attached = try decoder.decode(DesktopOptions.self,
            from: Data((legacy.dropLast() + #","attachToNotch":true}"#).utf8))
        precondition(defaults.attachToNotch != true && attached.attachToNotch == true)
        let lines = ["第一行歌词", "窗外的星光 · A longer line of lyrics for the small screen", "下一行歌词"]
            .enumerated().map { i, text in
                DesktopLine(startMs: i * 5000, endMs: (i + 1) * 5000, text: text,
                            translation: "Translation", words: [])
            }
        let song = DesktopSnapshot(title: "窗外的星光", artist: "XL Music", playing: false,
                                   positionMs: 7000, lines: lines, appearance: options)
        var clock = DesktopLyricsClock()
        clock.apply(.snapshot(song, durationMs: 15000), at: 0)
        clock.apply(.clock(positionMs: 7100, playing: true), at: 100)
        precondition(clock.snapshot(at: 200)?.appearance == options)
        for notch: CGFloat in [0, 32] {
            for bilingual in [true, false] {
                let layout = IslandLayout(notch: notch, bilingual: bilingual)
                for n in 0...20 {
                    let phase = CGFloat(n) / 20
                    let size = layout.size(gap: 202, phase: phase)
                    precondition(abs(layout.phase(height: size.height) - phase) < 0.0001)
                    if n == 20 {
                        precondition(size.width == 520 && size.height == notch + (bilingual ? 236 : 200))
                    }
                }
            }
        }
        let mono = DesktopSnapshot(title: song.title, artist: song.artist, playing: false,
            positionMs: 7000, lines: ["上一句", "窗外的星光", "下一句"].enumerated().map { i, text in
                DesktopLine(startMs: i * 5000, endMs: (i + 1) * 5000, text: text, translation: nil, words: [])
            }, appearance: options)
        let contrast = DesktopSnapshot(title: song.title, artist: song.artist, playing: false,
            positionMs: 7500, lines: ["", "████", "████"].enumerated().map { i, text in
                DesktopLine(startMs: i * 5000, endMs: (i + 1) * 5000, text: text, translation: nil, words: [])
            }, appearance: options)
        let frames: [(String, CGFloat, CGFloat, CGFloat, Bool)] = [
            ("desktop", 620, 300, 0, false), ("small", 260, 110, 0, false),
            ("capsule", 370, 40, 0, false), ("notch", 410, 66, 32, false),
            ("quarter", 407.5, 80, 0, true), ("half", 445, 120, 0, true), ("opening", 490, 168, 0, true), ("floating", 520, 236, 0, false),
            ("expanded", 520, 268, 32, false), ("mono", 520, 200, 0, true), ("contrast", 520, 200, 0, true)
        ]
        for (name, width, height, notch, single) in frames {
            let view = LyricsContent(song: name == "contrast" ? contrast : single ? mono : song, options: options, duration: 15000,
                                     island: name != "desktop" && name != "small",
                                     notch: notch, cover: nil, bilingual: !single)
            let host = NSHostingView(rootView: view)
            host.frame = CGRect(x: 0, y: 0, width: width, height: height)
            host.layoutSubtreeIfNeeded()
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            if name == "notch" || name == "capsule" {
                // A quarter of the way across is inside the played portion for both layouts.
                let edge = bitmap.colorAt(x: bitmap.pixelsWide / 4, y: bitmap.pixelsHigh - 1)?
                    .usingColorSpace(.sRGB)
                precondition((edge?.blueComponent ?? 1) < 0.25, "Keep the progress bar inside the island")
                let inset = name == "notch" ? 6 : 5
                let pixel = Int(CGFloat(inset) * CGFloat(bitmap.pixelsHigh) / height)
                let rail = bitmap.colorAt(x: bitmap.pixelsWide / 4, y: bitmap.pixelsHigh - pixel)?.usingColorSpace(.sRGB)
                precondition((rail?.blueComponent ?? 0) > 0.65, "Missing progress rail")
            }
            if name == "mono" || name == "half" || name == "opening" {
                let phase = view.layout.phase(height: height)
                let expected = width / 2 - 25 + 115 * phase
                let midY = 19 + 56 * phase
                let scale = CGFloat(bitmap.pixelsWide) / width
                let pixels = (Int((expected - 75) * scale)...Int((expected + 75) * scale)).filter { x in
                    (Int((midY - 8) * scale)...Int((midY + 8) * scale)).contains { y in
                        (bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.redComponent ?? 0) > 0.6
                    }
                }
                precondition(!pixels.isEmpty, "The moving lyric must remain visible")
                let midpoint = CGFloat(pixels.first! + pixels.last!) / (2 * scale)
                precondition(abs(midpoint - expected) < 3, "Current lyric must remain centered")
            }
            if name == "contrast" {
                let scale = CGFloat(bitmap.pixelsWide) / width
                func brightness(_ x: Int, _ y: Int) -> CGFloat {
                    bitmap.colorAt(x: Int(CGFloat(x) * scale), y: Int(CGFloat(y) * scale))!
                        .usingColorSpace(.sRGB)!.redComponent
                }
                let played = brightness(340, 75)
                let pending = brightness(360, 75)
                let next = brightness(360, 103)
                precondition(played > pending + 0.2 && next > 0.3 && abs(pending - next) < 0.01)
            }
            let png = bitmap.representation(using: .png, properties: [:])!
            precondition(png.count > 1000)
            try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name + ".png"))
        }
    }
}
