// Run in the workspace root with "swift scripts/icons.swift" on macOS.
// Generates the two XL marks and derives platform icons from the light master.
import CoreGraphics
import Foundation
import ImageIO

let base = URL(fileURLWithPath: "apps/xl_music", isDirectory: true)
let masterURL = base.appendingPathComponent("assets/branding/xlmusic-app-icon.png")
let darkURL = base.appendingPathComponent("assets/branding/xlmusic-app-icon-dark.png")
let porcelain = CGColor(srgbRed: 234.0 / 255, green: 244.0 / 255,
                       blue: 250.0 / 255, alpha: 1)
let ink = CGColor(srgbRed: 21.0 / 255, green: 41.0 / 255,
                 blue: 61.0 / 255, alpha: 1)

func mark(background: CGColor, foreground: CGColor) -> Data {
    let context = CGContext(
        data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(background)
    context.addPath(CGPath(roundedRect: CGRect(x: 88, y: 88, width: 848, height: 848),
                           cornerWidth: 192, cornerHeight: 192, transform: nil))
    context.fillPath()

    context.setStrokeColor(foreground)
    context.setLineWidth(88)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.move(to: CGPoint(x: 264, y: 663))
    context.addLine(to: CGPoint(x: 485, y: 361))
    context.move(to: CGPoint(x: 485, y: 663))
    context.addLine(to: CGPoint(x: 264, y: 361))
    context.move(to: CGPoint(x: 630, y: 663))
    context.addLine(to: CGPoint(x: 630, y: 361))
    context.addLine(to: CGPoint(x: 766, y: 361))
    context.strokePath()

    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(destination))
    return data as Data
}

try mark(background: porcelain, foreground: ink).write(to: masterURL)
try mark(background: ink, foreground: porcelain).write(to: darkURL)
let masterBytes = try Data(contentsOf: masterURL)
guard let source = CGImageSourceCreateWithData(masterBytes as CFData, nil),
      let master = CGImageSourceCreateImageAtIndex(source, 0, nil),
      master.width == 1024, master.height == 1024 else {
    fatalError("Expected a 1024 × 1024 master icon at \(masterURL.path)")
}

func png(_ pixels: Int, opaque: Bool = false) -> Data {
    if pixels == master.width && !opaque { return masterBytes }

    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let alpha = opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
        bytesPerRow: 0, space: space, bitmapInfo: alpha.rawValue
    )!
    let bounds = CGRect(x: 0, y: 0, width: pixels, height: pixels)
    if opaque {
        // iOS masks the opaque tile itself. Extend the same porcelain color.
        context.setFillColor(porcelain)
        context.fill(bounds)
    } else {
        context.clear(bounds)
    }
    context.interpolationQuality = .high
    context.draw(master, in: bounds)

    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(destination))
    return data as Data
}

struct Catalog: Decodable {
    struct Entry: Decodable { let size, scale, filename: String }
    let images: [Entry]
}

for platform in ["ios", "macos"] {
    let root = base.appendingPathComponent("\(platform)/Runner/Assets.xcassets/AppIcon.appiconset")
    let src = try Data(contentsOf: root.appendingPathComponent("Contents.json"))
    for entry in try JSONDecoder().decode(Catalog.self, from: src).images {
        let width = Double(entry.size.split(separator: "x")[0])!
        let scale = Int(entry.scale.dropLast())!
        let bytes = png(Int(width * Double(scale)), opaque: platform == "ios")
        try bytes.write(to: root.appendingPathComponent(entry.filename))
    }
}

for (folder, size) in ["mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192] {
    try png(size).write(to: base.appendingPathComponent("android/app/src/main/res/mipmap-\(folder)/ic_launcher.png"))
}

for scale in 1...3 {
    let suffix = scale == 1 ? "" : "@\(scale)x"
    try png(scale * 72).write(to: base.appendingPathComponent("ios/Runner/Assets.xcassets/LaunchImage.imageset/LaunchImage\(suffix).png"))
}

var header = Data([0, 0, 1, 0, 5, 0]), data = Data()
for size in [16, 32, 48, 64, 256] {
    let image = png(size)
    let width = UInt8(truncatingIfNeeded: size)
    header.append(contentsOf: [width, width, 0, 0, 1, 0, 32, 0])
    for value in [image.count, 6 + 5 * 16 + data.count] {
        withUnsafeBytes(of: UInt32(value).littleEndian) { header.append(contentsOf: $0) }
    }
    data.append(image)
}
try (header + data).write(to: base.appendingPathComponent("windows/runner/resources/app_icon.ico"))

// Linux desktop icon (256x256)
try png(256).write(to: base.appendingPathComponent("linux/runner/xlmusic.png"))

// High-resolution 1024x1024 icon export for visual review
let uiCheckDir = base.appendingPathComponent("build/ui-check", isDirectory: true)
try FileManager.default.createDirectory(at: uiCheckDir, withIntermediateDirectories: true)
try png(1024).write(to: uiCheckDir.appendingPathComponent("XL-icon.png"))
