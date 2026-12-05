import AppKit
import CoreGraphics
import ImageIO

let sourceURL = URL(fileURLWithPath: CommandLine.arguments[1])
let destinationURL = URL(fileURLWithPath: CommandLine.arguments[2])
guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
      let master = CGImageSourceCreateImageAtIndex(source, 0, nil),
      master.width == master.height,
      let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
    fputs("无法读取方形 App 图标。\n", stderr)
    exit(1)
}

func encodedSize(_ size: Int) -> Data {
    var bigEndian = UInt32(size).bigEndian
    return withUnsafeBytes(of: &bigEndian) { Data($0) }
}
var contents = Data()
for (tag, pixels) in [("icp4", 16), ("icp5", 32), ("icp6", 64), ("ic07", 128), ("ic08", 256), ("ic09", 512), ("ic10", 1024)] {
    let scaled = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                           bytesPerRow: pixels * 4, space: colorSpace,
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    scaled.interpolationQuality = .high
    scaled.draw(master, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
    let png = NSBitmapImageRep(cgImage: scaled.makeImage()!).representation(using: .png, properties: [:])!
    contents.append(Data(tag.utf8))
    contents.append(encodedSize(png.count + 8))
    contents.append(png)
}
var icon = Data("icns".utf8)
icon.append(encodedSize(contents.count + 8))
icon.append(contents)
try icon.write(to: destinationURL)
