import AppKit
import Darwin
import Foundation

@main
enum DesktopLyricsHelper {
    @MainActor
    static func main() {
        guard CommandLine.arguments.dropFirst() == ["--stdio-v1"],
              DesktopLyricsReceiver.hasInheritedPipes() else { return }

        signal(SIGPIPE, SIG_IGN)
        signal(SIGTERM, SIG_IGN)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let host = DesktopLyricsHost()
        app.delegate = host
        withExtendedLifetime(host) { app.run() }
    }
}

@MainActor
private final class DesktopLyricsHost: NSObject, NSApplicationDelegate {
    private var clock = DesktopLyricsClock()
    private var last: DesktopSnapshot?
    private let overlays = LyricsOverlays { command in
        try? DesktopLyricsReceiver.write(command.frame, to: .standardOutput)
    }
    private var panel: DesktopLyricsPanel?
    private var timer: Timer?
    private var termination: DispatchSourceSignal?
    private var stopped = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termination.setEventHandler { [weak self] in self?.finish() }
        termination.resume()
        self.termination = termination

        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.render(at: DesktopLyricsClock.nowMs) }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try DesktopLyricsReceiver.run(input: STDIN_FILENO, output: .standardOutput) { update in
                    let now = DesktopLyricsClock.nowMs
                    DispatchQueue.main.sync { [weak self] in self?.accept(update, at: now) }
                }
            } catch {
                // IPC errors may contain a decoding path; keep failure output silent.
            }
            DispatchQueue.main.async { [weak self] in self?.finish() }
        }
    }

    private func accept(_ update: DesktopLyricsUpdate, at now: UInt64) {
        guard !stopped else { return }
        clock.apply(update, at: now)
        render(at: now)
    }

    private func render(at now: UInt64) {
        let snapshot = clock.snapshot(at: now)
        guard snapshot != last else { return }
        last = snapshot
        overlays.update(snapshot, duration: clock.durationMs)
        if let snapshot, snapshot.appearance == nil {
            if panel == nil { panel = DesktopLyricsPanel() }
            panel?.update(snapshot)
        } else {
            panel?.close()
            panel = nil
        }
    }

    private func finish() {
        guard !stopped else { return }
        cleanUp()
        NSApplication.shared.terminate(nil)
    }

    private func cleanUp() {
        stopped = true
        timer?.invalidate()
        timer = nil
        termination?.cancel()
        termination = nil
        clock.apply(.clear, at: DesktopLyricsClock.nowMs)
        render(at: DesktopLyricsClock.nowMs)
    }

    func applicationWillTerminate(_ notification: Notification) {
        cleanUp()
    }
}
