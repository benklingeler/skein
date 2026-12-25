// Draws the app icon into an .iconset folder. Run it through scripts/icon.sh.
import AppKit

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha
    )
}

func render(_ pixels: Int) -> Data {
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: CGFloat(pixels) / 1024, y: -CGFloat(pixels) / 1024)

    // macOS icon grid: 824 pt tile centered on a 1024 canvas.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    context.addPath(CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil))
    context.setFillColor(color(0x1B1F22))
    context.fillPath()
    // Keeps the tile visible on a dark Dock.
    context.addPath(CGPath(
        roundedRect: tile.insetBy(dx: 3, dy: 3), cornerWidth: 182, cornerHeight: 182, transform: nil
    ))
    context.setStrokeColor(color(0xFFFFFF, 0.14))
    context.setLineWidth(6)
    context.strokePath()

    // The mark spans half of the tile's area, so it stays readable at 16 pixels.
    let side: CGFloat = 640
    let box = CGRect(x: 512 - side / 2, y: 512 - side / 2, width: side, height: side)
    for (wing, fill) in zip(Mark.wings(in: box), [0xFFFFFF, 0xFF6A52] as [UInt32]) {
        context.addPath(wing)
        context.setFillColor(color(fill))
        context.fillPath()
    }

    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

let folder = URL(filePath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try render(size).write(to: folder.appending(path: "icon_\(size)x\(size).png"))
    try render(size * 2).write(to: folder.appending(path: "icon_\(size)x\(size)@2x.png"))
}
