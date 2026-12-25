import AppKit
import Testing
@testable import TerminalPrototype

struct SolarIconTests {
    @Test(arguments: SolarIcon.allCases)
    func drawsATemplateThatFitsTheStatusFrame(icon: SolarIcon) throws {
        let image = icon.image
        #expect(image.isTemplate)
        #expect(image.size == NSSize(width: 16, height: 16))

        let picture = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let alphas = (0 ..< picture.pixelsWide).flatMap { x in
            (0 ..< picture.pixelsHigh).map { y in picture.colorAt(x: x, y: y)?.alphaComponent ?? 0 }
        }
        #expect(alphas.contains { $0 > 0.9 })
        #expect(alphas.contains { $0 < 0.1 })
    }
}
