import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers
#if canImport(FlutterMacOS)
import FlutterMacOS
#endif

enum CoverReader {
  #if canImport(FlutterMacOS)
  private static let queue = DispatchQueue(label: "com.xinglanzhenke.xlmusic.cover", qos: .utility)

  static func register(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.xinglanzhenke.xlmusic/cover", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, reply in
      guard ["thumbnail", "largeArtwork", "artistThumbnail"].contains(call.method),
            let path = call.arguments as? String else {
        reply(FlutterMethodNotImplemented)
        return
      }
      queue.async {
        let bytes = call.method == "artistThumbnail"
          ? artistThumbnail(for: path)
          : thumbnail(for: path, large: call.method == "largeArtwork")
        DispatchQueue.main.async {
          reply(bytes.map { FlutterStandardTypedData(bytes: $0) })
        }
      }
    }
  }
  #endif

  private static let imageLimit = 4 * 1024 * 1024
  private static let tagLimit = 8 * 1024 * 1024

  static func thumbnail(for path: String, large: Bool = false) -> Data? {
    guard path.hasPrefix("/"), !path.utf8.contains(0), let file = AudioFile(path, largeArtwork: large),
          let magic = file.read(at: 0, count: 12) else { return nil }
    if let embedded = embeddedThumbnail(file, magic: magic) { return embedded }
    guard plausibleAudio(file, magic: magic) else { return nil }
    return nearbyThumbnail(for: path, large: large)
  }

  static func artistThumbnail(for path: String) -> Data? {
    guard path.hasPrefix("/"), !path.utf8.contains(0), let file = AudioFile(path),
          let magic = file.read(at: 0, count: 12), plausibleAudio(file, magic: magic) else { return nil }
    return nearbyThumbnail(for: path, stems: ["artist"])
  }

  private static func plausibleAudio(_ file: AudioFile, magic: Data) -> Bool {
    if magic.matches("fLaC", at: 0) {
      return file.size > 42 && magic[4] & 0x7f == 0 && magic.integer(at: 5, bytes: 3) == 34
    }
    if magic.matches("ID3", at: 0), let bytes = magic.syncSafe(at: 6) {
      return file.size > UInt64(10 + bytes)
    }
    return magic.matches("ftyp", at: 4) ||
      magic.matches("OggS", at: 0) ||
      magic.matches("caff", at: 0) ||
      magic.matches("wvpk", at: 0) ||
      (magic.matches("RIFF", at: 0) && magic.matches("WAVE", at: 8)) ||
      (magic.matches("FORM", at: 0) && (magic.matches("AIFF", at: 8) || magic.matches("AIFC", at: 8))) ||
      (magic[0] == 0xff && magic[1] & 0xe0 == 0xe0)
  }

  private static func embeddedThumbnail(_ file: AudioFile, magic: Data) -> Data? {
    if magic.matches("fLaC", at: 0) {
      return flacCover(file)
    }
    if magic.matches("ID3", at: 0) {
      return id3Cover(file, at: 0, end: file.size)
    }
    if (magic.matches("RIFF", at: 0) && magic.matches("WAVE", at: 8)) ||
        (magic.matches("FORM", at: 0) &&
          (magic.matches("AIFF", at: 8) || magic.matches("AIFC", at: 8))) {
      return chunkCover(file, littleEndian: magic.matches("RIFF", at: 0))
    }
    // MP4/M4A artwork sits under moov/udta/meta/ilst/covr/data.
    var remaining = 512
    return mp4Cover(file, start: 0, end: file.size, level: .root, remaining: &remaining)
  }

  private static func nearbyThumbnail(for path: String, stems: [String]? = nil, large: Bool = false) -> Data? {
    let audio = URL(fileURLWithPath: path)
    let folder = audio.deletingLastPathComponent()
    let stems = stems ?? [audio.deletingPathExtension().lastPathComponent, "cover", "folder", "front"]
    let extensions = ["jpg", "jpeg", "png", "webp"]
    var attempts = 0
    for stem in stems {
      for suffix in extensions {
        let imagePath = folder.appendingPathComponent("\(stem).\(suffix)").path
        guard imagePath != path, let file = AudioFile(imagePath, largeArtwork: large),
              file.size > 0, file.size <= imageLimit else { continue }
        attempts += 1
        if let bytes = file.read(at: 0, count: Int(file.size)),
           let thumbnail = makeThumbnail(bytes, from: file) {
          return thumbnail
        }
        if attempts == 4 { return nil }
      }
    }
    return nil
  }

  private static func flacCover(_ file: AudioFile) -> Data? {
    var offset: UInt64 = 4
    var fallback: Data?
    for _ in 0..<256 {
      guard let header = file.read(at: offset, count: 4) else { break }
      let count = header.integer(at: 1, bytes: 3)
      offset += 4
      guard UInt64(count) <= file.size - offset else { break }
      if header[0] & 0x7f == 6, count >= 32, count <= imageLimit + 4096,
         let block = file.read(at: offset, count: count),
         let (type, image) = flacPicture(block), type == 3 || fallback == nil,
         let thumb = makeThumbnail(image, from: file) {
        if type == 3 { return thumb }
        fallback = thumb
      }
      offset += UInt64(count)
      if header[0] & 0x80 != 0 { break }
    }
    return fallback
  }

  private static func flacPicture(_ block: Data) -> (Int, Data)? {
    let type = block.integer(at: 0, bytes: 4)
    let mimeLength = block.integer(at: 4, bytes: 4)
    guard mimeLength <= block.count - 32, !block.matches("-->", at: 8) else {
      return nil
    }
    let description = 8 + mimeLength
    let descriptionLength = block.integer(at: description, bytes: 4)
    guard descriptionLength <= block.count - mimeLength - 32 else { return nil }
    let imageLengthAt = description + 20 + descriptionLength
    let count = block.integer(at: imageLengthAt, bytes: 4)
    let imageAt = imageLengthAt + 4
    guard count > 0, count <= imageLimit, count <= block.count - imageAt else { return nil }
    return (type, block.subdata(in: imageAt..<(imageAt + count)))
  }

  private static func id3Cover(_ file: AudioFile, at offset: UInt64, end: UInt64) -> Data? {
    guard end >= offset, end - offset >= 10,
          let header = file.read(at: offset, count: 10), header.matches("ID3", at: 0),
          (2...4).contains(header[3]),
          let tagSize = header.syncSafe(at: 6), tagSize <= tagLimit,
          UInt64(tagSize) <= end - offset - 10,
          var tag = file.read(at: offset + 10, count: tagSize) else { return nil }
    let version = header[3]
    let unsynced = header[5] & 0x80 != 0
    if version == 2 && header[5] & 0x40 != 0 { return nil }
    if version < 4 && unsynced { tag = undoUnsync(tag) }
    var frameAt = 0
    if version >= 3 && header[5] & 0x40 != 0 {
      guard tag.count >= 4 else { return nil }
      if version == 4 {
        guard let size = tag.syncSafe(at: 0), size >= 4 else { return nil }
        frameAt = size
      } else {
        frameAt = 4 + tag.integer(at: 0, bytes: 4)
      }
    }

    var fallback: Data?
    let headerSize = version == 2 ? 6 : 10
    for _ in 0..<1024 {
      guard frameAt <= tag.count - headerSize, tag[frameAt] != 0 else { break }
      let dataAt = frameAt + headerSize
      let count: Int?
      switch version {
      case 2: count = tag.integer(at: frameAt + 3, bytes: 3)
      case 3: count = tag.integer(at: frameAt + 4, bytes: 4)
      default: count = tag.syncSafe(at: frameAt + 4)
      }
      guard let count, count <= tag.count - dataAt else { break }
      defer { frameAt = dataAt + count }
      guard count > 0, count <= imageLimit + 4096,
            tag.matches(version == 2 ? "PIC" : "APIC", at: frameAt) else { continue }
      let flags: UInt8 = version == 2 ? 0 : tag[frameAt + 9]
      // Compressed and encrypted frames require additional decoders.
      if version == 3 && flags & 0xc0 != 0 { continue }
      if version == 4 && flags & 0x0c != 0 { continue }
      let grouped = version == 3 ? flags & 0x20 != 0 : flags & 0x40 != 0
      let indicator = version == 4 && flags & 0x01 != 0
      var frame = tag.subdata(in: dataAt..<(dataAt + count))
      if version == 4 && (unsynced || flags & 0x02 != 0) { frame = undoUnsync(frame) }
      let content = (grouped ? 1 : 0) + (indicator ? 4 : 0)
      guard let (type, image) = id3Picture(frame, at: content, version: version),
            type == 3 || fallback == nil, let thumb = makeThumbnail(image, from: file)
      else { continue }
      if type == 3 { return thumb }
      fallback = thumb
    }
    return fallback
  }

  private static func id3Picture(_ frame: Data, at start: Int, version: UInt8) -> (UInt8, Data)? {
    guard start < frame.count - 4, frame[start] <= 3,
          !frame.matches("-->", at: start + 1) else { return nil }
    let typeAt: Int
    if version == 2 {
      typeAt = start + 4
    } else {
      guard let mimeEnd = frame[(start + 1)...].firstIndex(of: 0) else { return nil }
      typeAt = mimeEnd + 1
    }
    guard typeAt < frame.count - 1 else { return nil }
    let width = frame[start] == 1 || frame[start] == 2 ? 2 : 1
    var description = typeAt + 1
    while description <= frame.count - width {
      if frame.integer(at: description, bytes: width) == 0 {
        let imageAt = description + width
        guard frame.count - imageAt <= imageLimit else { return nil }
        return (frame[typeAt], frame.subdata(in: imageAt..<frame.count))
      }
      description += width
    }
    return nil
  }

  private static func undoUnsync(_ input: Data) -> Data {
    var bytes = Data(capacity: input.count)
    var escaped = false
    for byte in input {
      if !escaped || byte != 0 { bytes.append(byte) }
      escaped = byte == 0xff
    }
    return bytes
  }

  private static func chunkCover(_ file: AudioFile, littleEndian: Bool) -> Data? {
    var offset: UInt64 = 12
    for _ in 0..<512 {
      guard let header = file.read(at: offset, count: 8) else { break }
      offset += 8
      let count = UInt64(header.integer(at: 4, bytes: 4, littleEndian: littleEndian))
      guard count <= file.size - offset else { break }
      if header.matches("ID3 ", at: 0) || header.matches("id3 ", at: 0),
         let cover = id3Cover(file, at: offset, end: offset + count) {
        return cover
      }
      offset += count + (count & 1)
    }
    return nil
  }

  private enum AtomLevel {
    case root, movie, user, metadata, items, cover

    func child(_ header: Data) -> AtomLevel? {
      switch self {
      case .root: return header.matches("moov", at: 4) ? .movie : nil
      case .movie:
        if header.matches("udta", at: 4) { return .user }
        return header.matches("meta", at: 4) ? .metadata : nil
      case .user: return header.matches("meta", at: 4) ? .metadata : nil
      case .metadata: return header.matches("ilst", at: 4) ? .items : nil
      case .items: return header.matches("covr", at: 4) ? .cover : nil
      case .cover: return nil
      }
    }
  }

  private static func mp4Cover(
    _ file: AudioFile, start: UInt64, end: UInt64, level: AtomLevel, remaining: inout Int
  ) -> Data? {
    var offset = start
    while remaining > 0, offset < end, end - offset >= 8 {
      remaining -= 1
      guard let header = file.read(at: offset, count: 8) else { break }
      var atomSize = UInt64(header.integer(at: 0, bytes: 4))
      var headerSize: UInt64 = 8
      if atomSize == 0 { atomSize = end - offset }
      if atomSize == 1 {
        guard end - offset >= 16, let size = file.read(at: offset + 8, count: 8) else { break }
        atomSize = UInt64(size.integer(at: 0, bytes: 4)) << 32 |
          UInt64(size.integer(at: 4, bytes: 4))
        headerSize = 16
      }
      guard atomSize >= headerSize, atomSize <= end - offset else { break }
      let payload = offset + headerSize
      let stop = offset + atomSize
      if level == .cover, header.matches("data", at: 4), stop - payload > 8,
         stop - payload - 8 <= imageLimit,
         let image = file.read(at: payload + 8, count: Int(stop - payload - 8)),
         let thumb = makeThumbnail(image, from: file) {
        return thumb
      }
      if let child = level.child(header) {
        let flags: UInt64 = child == .metadata ? 4 : 0
        if stop - payload >= flags,
           let cover = mp4Cover(file, start: payload + flags, end: stop,
                               level: child, remaining: &remaining) {
          return cover
        }
      }
      offset = stop
    }
    return nil
  }

  private static func makeThumbnail(_ image: Data, from file: AudioFile) -> Data? {
    // ImageIO accepts other document and image containers. Embedded covers
    // only need single raster images, so reject other inputs before decoding.
    let isJPEG = image.count >= 3 && image[0] == 0xff && image[1] == 0xd8 && image[2] == 0xff
    let isPNG = image.count >= 8 && image[0] == 0x89 && image.matches("PNG\r\n\u{1a}\n", at: 1)
    let isWebP = image.matches("RIFF", at: 0) && image.matches("WEBP", at: 8)
    guard isJPEG || isPNG || isWebP, file.remainingImages > 0 else { return nil }
    file.remainingImages -= 1
    let uncached = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let source = CGImageSourceCreateWithData(image as CFData, uncached),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, uncached) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int,
          (1...8192).contains(width), (1...8192).contains(height), width * height <= 32_000_000
    else { return nil }
    let options = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: file.largeArtwork ? 1024 : 512,
    ] as CFDictionary
    guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
      output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(destination, thumbnail,
      [kCGImageDestinationLossyCompressionQuality: file.largeArtwork ? 0.92 : 0.85] as CFDictionary)
    guard CGImageDestinationFinalize(destination), output.length <= 1024 * 1024 else { return nil }
    return output as Data
  }
}

private final class AudioFile {
  let size: UInt64
  let largeArtwork: Bool
  private let input: FileHandle
  private var remainingBytes = 12 * 1024 * 1024
  var remainingImages = 8

  init?(_ path: String, largeArtwork: Bool = false) {
    // Refuse devices, pipes and substituted links. Non-blocking open lets
    // fstat reject a pipe without waiting for its writer.
    let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
    guard descriptor >= 0 else { return nil }
    var info = stat()
    guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size >= 0 else {
      close(descriptor)
      return nil
    }
    self.largeArtwork = largeArtwork
    size = UInt64(info.st_size)
    input = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
  }

  func read(at offset: UInt64, count: Int) -> Data? {
    guard count >= 0, count <= remainingBytes, offset <= size, UInt64(count) <= size - offset
    else { return nil }
    if count == 0 { return Data() }
    remainingBytes -= count
    do {
      try input.seek(toOffset: offset)
      guard let data = try input.read(upToCount: count), data.count == count else { return nil }
      return data
    } catch {
      return nil
    }
  }
}

private extension Data {
  func matches(_ text: String, at offset: Int) -> Bool {
    let bytes = text.utf8
    guard offset <= count, bytes.count <= count - offset else { return false }
    return self[offset..<(offset + bytes.count)].elementsEqual(bytes)
  }

  func integer(at offset: Int, bytes: Int, littleEndian: Bool = false) -> Int {
    var result = 0
    for i in 0..<bytes {
      result = result << 8 | Int(self[offset + (littleEndian ? bytes - 1 - i : i)])
    }
    return result
  }

  func syncSafe(at offset: Int) -> Int? {
    var result = 0
    for index in offset..<(offset + 4) {
      guard self[index] < 128 else { return nil }
      result = result << 7 | Int(self[index])
    }
    return result
  }
}
