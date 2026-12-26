// Compile alongside macos/Runner/LocalAudioAnalysis.swift with swiftc -O.
import AVFoundation

@main
enum AudioCheck {
  static func main() throws {
    let export = CommandLine.arguments.dropFirst().first
    let directory = export.map { URL(fileURLWithPath: $0, isDirectory: true) } ??
      FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { if export == nil { try? FileManager.default.removeItem(at: directory) } }
    func sample(_ name: String, _ hz: Double, _ bpm: Double, _ gain: Float,
                rate: Double = 44100, stereo: Bool = false) throws -> [Double]? {
      let url = directory.appendingPathComponent(name)
      let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: stereo ? 2 : 1)!
      let length = AVAudioFrameCount(rate * 12)
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: length)!
      buffer.frameLength = length
      if stereo { buffer.floatChannelData![0].update(repeating: 0, count: Int(length)) }
      let data = buffer.floatChannelData![stereo ? 1 : 0]
      for i in 0..<Int(length) {
        let t = Double(i) / rate
        let phase = (t * bpm / 60).truncatingRemainder(dividingBy: 1)
        data[i] = gain * Float(sin(t * hz * 2 * .pi) * (0.1 + 0.9 * exp(-phase * 10)))
      }
      try autoreleasepool {
        // WAV and AIFF store interleaved frames. The client buffer above
        // remains planar so we can test a silent left channel independently.
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        let file = try AVAudioFile(forWriting: url, settings: settings)
        try file.write(from: buffer)
      }
      let vector = try LocalAudioAnalysis.analyze(url)
      if export != nil {
        try JSONEncoder().encode(vector).write(to: url.appendingPathExtension("json"))
      }
      return vector
    }
    let a = try sample("base.wav", 220, 120, 0.8)!
    let b = try sample("soft.aiff", 225, 120, 0.2)!
    let c = try sample("high.wav", 3200, 80, 0.8)!
    print("Estimated BPM", a[11], b[11], c[11], "confidence", a[12], b[12], c[12])
    precondition(a.count == 13 && a[2] > 0.9 && b[2] > 0.9 && c[6] > 0.9)
    precondition(abs(a[11]-120) < 2 && abs(c[11]-80) < 2 && a[12] > 0.18)
    // Empty high bands at low sample rates must not retain prior-frame
    // power. A silent left channel must not hide music on the right.
    for rate in [8000.0, 16000, 48000, 88200, 96000, 192000] {
      let s = try sample("band-\(rate).wav", 225, 120, 0.5, rate: rate, stereo: true)!
      precondition(s.count == 13 && s[2] > 0.9)
      precondition(abs(s.prefix(10).reduce(0, +) - 1) < 0.00001)
      if rate == 8000 { precondition(s.suffix(from: 7).prefix(3).allSatisfy { $0 == 0 }) }
    }
    // A stationary tone can have strong FFT-bin periodicity, not a beat.
    for hz in [112.0, 225.0, 440.0, 1020.0] {
      let steady = try sample("steady-\(hz).wav", hz, 0, 0.6)!
      precondition(steady[12] < 0.18, "False beat on steady tone at \(hz) Hz")
    }
    var errors = [Double]()
    for bpm in [65.0,72,81,90,96,110,119,126,134,150,165,176,180] {
      let beat = try sample("beat-\(bpm).wav",225,bpm,0.6)!
      errors.append(abs(beat[11]-bpm))
      precondition(beat[12] > 0.18)
    }
    print("Pulse tests", errors.count, "mean BPM error",errors.reduce(0,+)/Double(errors.count),"worst",errors.max()!)
    precondition(errors.max()! < 1)
    let silent = try sample("quiet.wav", 0, 80, 0)
    precondition(silent == nil)
    let bad = directory.appendingPathComponent("bad.wav")
    try Data([0,1,2,3]).write(to: bad)
    let invalid = try? LocalAudioAnalysis.analyze(bad)
    precondition(invalid == nil)
  }
}
