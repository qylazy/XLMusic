import Accelerate
import AVFoundation
#if canImport(FlutterMacOS)
import FlutterMacOS
#endif

enum LocalAudioAnalysis {
  #if canImport(FlutterMacOS)
  static func register(_ messenger: FlutterBinaryMessenger) {
    let queue = DispatchQueue(label: "xlmusic.audio.analysis", qos: .utility)
    let channel = FlutterMethodChannel(
      name: "com.xinglanzhenke.xlmusic/local-audio", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, reply in
      guard call.method == "analyze", let path = call.arguments as? String else {
        reply(FlutterMethodNotImplemented)
        return
      }
      queue.async {
        let vector = autoreleasepool { try? analyze(URL(fileURLWithPath: path)) }
        DispatchQueue.main.async { reply(vector) }
      }
    }
  }
  #endif

  // Ten spectral power shares, loudness variation, BPM and beat confidence.
  static func analyze(_ url: URL) throws -> [Double]? {
    let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
    let format = file.processingFormat
    let rate = format.sampleRate
    guard (8000...192000).contains(rate), file.length >= Int64(rate),
          (1...8).contains(format.channelCount) else { return nil }
    let n = rate > 64000 ? 4096 : 2048
    let hop = Int(rate / 100)
    let count = min(Int(file.length), Int(rate * 10))
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
          let plan = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(n), .FORWARD) else { return nil }
    defer { vDSP_DFT_DestroySetup(plan) }
    let edges = [80, 160, 320, 640, 1250, 2500, 5000, 8000, 12000].map(Double.init)
    // Each band includes its upper edge. Drop DC and clip the final bands
    // to Nyquist, including empty bands at lower sample rates.
    let ends = edges.map { min(n / 2, Int($0 * Double(n) / rate) + 1) } + [n / 2]
    var window = [Float](repeating: 0, count: n)
    vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
    let zero = [Float](repeating: 0, count: n)
    var input = zero, real = zero, imag = zero
    var power = [Double](repeating: 0, count: ends.count)
    var bins = [Double](repeating: 0, count: n / 2)
    var spectrum = [Double](repeating: 0, count: 10)
    var levels = [Double]()
    levels.reserveCapacity(3000)
    var correlations = [Double](repeating: 0, count: 96)
    var segments = 0
    let length = Int(file.length)
    let starts = length <= count ? [0] : [0.15, 0.5, 0.85].map {
      min(length - count, max(0, Int(Double(length) * $0) - count/2))
    }
    var tail: AVAudioPCMBuffer?
    for start in Set(starts).sorted() {
      file.framePosition = Int64(start)
      try file.read(into: buffer, frameCount: AVAudioFrameCount(count))
      // AVAudioFile may stop at a packet boundary even for PCM. Complete
      // the same window as the portable decoder before taking percentiles.
      if buffer.frameLength < buffer.frameCapacity && tail == nil {
        tail = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192)
      }
      while buffer.frameLength < buffer.frameCapacity, let tail {
        let offset = buffer.frameLength
        try file.read(into: tail, frameCount: min(tail.frameCapacity, buffer.frameCapacity - offset))
        guard tail.frameLength > 0, let src = tail.floatChannelData,
              let dst = buffer.floatChannelData else { break }
        for channel in 0..<Int(format.channelCount) {
          (dst[channel] + Int(offset)).update(from: src[channel], count: Int(tail.frameLength))
        }
        buffer.frameLength += tail.frameLength
      }
      guard let channels = buffer.floatChannelData, buffer.frameLength >= n else { continue }
      // Use the louder channel to avoid phase cancellation on stereo files.
      var channel = 0
      if format.channelCount > 1 {
        var peak: Float = -1
        for i in 0..<Int(format.channelCount) {
          var rms: Float = 0
          vDSP_rmsqv(channels[i], 1, &rms, vDSP_Length(buffer.frameLength))
          if rms > peak {
            peak = rms
            channel = i
          }
        }
      }
      var envelope = [Double]()
      envelope.reserveCapacity(Int(buffer.frameLength) / hop)
      var magnitudeSum = 0.0
      var previous = [Double](repeating: 0, count: 10)
      for offset in stride(from: 0, through: Int(buffer.frameLength) - n, by: hop) {
        vDSP_vmul(channels[channel] + offset, 1, window, 1, &input, 1, vDSP_Length(n))
        vDSP_DFT_Execute(plan, input, zero, &real, &imag)
        // Reuse the window buffer after the FFT. Accumulate in Double to
        // keep weak transients stable when a loud bin shares the same band.
        real.withUnsafeMutableBufferPointer { re in
          imag.withUnsafeMutableBufferPointer { im in
            var complex = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
            vDSP_zvmags(&complex, 1, &input, 1, vDSP_Length(n / 2))
          }
        }
        vDSP_vspdp(input, 1, &bins, 1, vDSP_Length(n / 2))
        bins.withUnsafeBufferPointer { values in
          var lower = 1
          for (band, upper) in ends.enumerated() {
            var sum = 0.0
            if upper > lower {
              vDSP_sveD(values.baseAddress! + lower, 1, &sum, vDSP_Length(upper - lower))
            }
            power[band] = sum
            lower = upper
          }
        }
        let total = power.reduce(0,+)
        guard total.isFinite else { return nil }
        let active = total > Double(n*n) * 1e-10
        if active { levels.append(10 * log10(total)) }
        var onset = 0.0
        for i in power.indices {
          if active { spectrum[i] += power[i] / total }
          let magnitude = sqrt(power[i])
          magnitudeSum += magnitude
          onset += max(0, magnitude - previous[i])
          previous[i] = magnitude
        }
        envelope.append(envelope.isEmpty ? 0 : onset)
      }
      guard envelope.count >= 300 else { continue }
      // Even a sustained note has periodic, tiny DFT changes. Pearson-like
      // normalization alone can turn them into a very "confident" tempo.
      // Require several actual attacks relative to this segment's level.
      let floor = 0.035 * magnitudeSum / Double(envelope.count)
      guard floor > 0 else { continue }
      segments += 1
      let strong = envelope.indices.lazy.filter { i in
        i > 0 && i + 1 < envelope.count &&
          envelope[i] > floor && envelope[i] > envelope[i - 1] && envelope[i] >= envelope[i + 1]
      }.prefix(4)
      guard strong.count >= 4 else { continue }
      let mean = envelope.reduce(0,+) / Double(envelope.count)
      let centered = envelope.map { $0 - mean }
      let energy = centered.reduce(0) { $0 + $1*$1 }
      guard energy > 0 else { continue }
      centered.withUnsafeBufferPointer { signal in
        guard let samples = signal.baseAddress else { return }
        for lag in 31...95 {
          var sum = 0.0
          vDSP_dotprD(samples, 1, samples + lag, 1, &sum, vDSP_Length(signal.count - lag))
          correlations[lag] += sum / energy
        }
      }
    }
    guard levels.count >= 50 else { return nil }
    levels.sort()
    let range = levels[levels.count*9/10] - levels[levels.count/10]
    let best = (32...94).max { correlations[$0] < correlations[$1] }!
    var lag = Double(best)
    do {
      // Sub-hop peak interpolation avoids forcing fast tempos to 3–5 BPM steps.
      let left = correlations[best - 1], right = correlations[best + 1]
      let curvature = 2 * correlations[best] - left - right
      if curvature > 1e-9 {
        lag += min(0.5, max(-0.5, 0.5 * (right - left) / curvature))
      }
    }
    let confidence = min(1, max(0, correlations[best] / Double(max(1, segments))))
    let bpm = confidence > 0 ? 60 * rate / (Double(hop) * lag) : 0
    return spectrum.map { $0 / Double(levels.count) } +
      [min(1, range/24), bpm, confidence]
  }
}
