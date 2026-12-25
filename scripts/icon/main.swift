// Draws the app icon into an .iconset folder. Run it through scripts/icon.sh.
import AppKit

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha
    )
}

let paper: UInt32 = 0xF4F4F1
let ink: UInt32 = 0x111315
let coral: UInt32 = 0xFF4B2E

func render(_ mark: Mark, _ pixels: Int) -> Data {
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: CGFloat(pixels) / mark.canvas, y: -CGFloat(pixels) / mark.canvas)

    context.addPath(CGPath(
        roundedRect: mark.tile, cornerWidth: mark.corner, cornerHeight: mark.corner, transform: nil
    ))
    context.clip()
    context.setFillColor(color(paper))
    context.fill(mark.tile)
    for (index, line) in mark.lines.enumerated() {
        context.addPath(line)
        context.setFillColor(color(index == mark.lines.count / 2 ? coral : ink))
        context.fillPath()
    }

    if mark.edge > 0 {
        let corner = mark.corner - mark.edge / 2
        context.addPath(CGPath(
            roundedRect: mark.tile.insetBy(dx: mark.edge / 2, dy: mark.edge / 2),
            cornerWidth: corner, cornerHeight: corner, transform: nil
        ))
        context.setStrokeColor(color(ink, 0.22))
        context.setLineWidth(mark.edge)
        context.strokePath()
    }

    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

let folder = URL(filePath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
// 16 and 32 points come only for Retina: macOS 27 puts a black frame around such small pictures on other displays,
// and scales the 128 pixel one down when they are missing. That one is also what a Retina Dock shows at 64 points.
let pictures: [(name: String, pixels: Int, mark: Mark)] = [
    ("16x16@2x", 32, .three),
    ("32x32@2x", 64, .five),
    ("128x128", 128, .seven),
    ("128x128@2x", 256, .eleven),
    ("256x256", 256, .eleven),
    ("256x256@2x", 512, .eleven),
    ("512x512", 512, .eleven),
    ("512x512@2x", 1024, .eleven),
]
for (name, pixels, mark) in pictures {
    try render(mark, pixels).write(to: folder.appending(path: "icon_\(name).png"))
}
