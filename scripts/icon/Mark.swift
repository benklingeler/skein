import CoreGraphics
import Foundation

/// The brand mark: lines of output, lifted by a wing that is not drawn. Small icons get fewer lines.
struct Mark {
    /// The side of the square the mark is drawn on. The small marks use one unit per pixel.
    let canvas: CGFloat
    let tile: CGRect
    let corner: CGFloat
    /// The outline that keeps a small light tile visible on white, inside the tile. The large mark has none:
    /// macOS 27 draws its own, and a second one makes the lines ragged.
    let edge: CGFloat
    /// From top to bottom. The middle one carries the accent color.
    let lines: [CGPath]

    /// 16 points: straight edges lie on whole pixels.
    static let three = Mark(canvas: 16, inset: 1, corner: 3.2, wing: (2.3, 1.9), lines: [
        (top: 3, lift: 1.6, crest: 9.4), (7, 2.6, 8.4), (11, 2.8, 7.2),
    ])

    /// 32 points: straight edges lie on whole pixels. The tile keeps exactly to the macOS icon grid, or macOS
    /// takes the dark lines for the background and paints the tile black.
    static let five = Mark(canvas: 32, inset: 3.125, corner: 5.8, wing: (4.4, 3.4), lines: [
        (top: 5, lift: 1.6, crest: 19.6), (10, 3.6, 18.2), (15, 5.2, 16.8), (20, 5.4, 15.2), (25, 4.4, 13.6),
    ])

    static let seven = Mark(lines: 7, lift: 1.15, edge: 9)
    static let eleven = Mark(lines: 11, lift: 1, edge: 0)

    /// A small mark with lines 2 units thick, placed one by one.
    private init(
        canvas: CGFloat, inset: CGFloat, corner: CGFloat, wing: (left: CGFloat, right: CGFloat),
        lines: [(top: CGFloat, lift: CGFloat, crest: CGFloat)]
    ) {
        self.canvas = canvas
        self.corner = corner
        tile = CGRect(x: 0, y: 0, width: canvas, height: canvas).insetBy(dx: inset, dy: inset)
        edge = 1
        self.lines = lines.map { line in
            Self.band(from: 0, to: canvas) { x in
                let top = line.top - line.lift * Self.bell(x - line.crest, x < line.crest ? wing.left : wing.right)
                return (top, top + 2)
            }
        }
    }

    /// A large mark on the macOS icon grid: an 824 pt tile centered on a 1024 canvas. The thickness of a line
    /// follows the distance to its neighbors, so lines never touch.
    private init(lines count: Int, lift: CGFloat, edge: CGFloat) {
        let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
        canvas = 1024
        corner = 185
        self.tile = tile
        self.edge = edge
        lines = (0 ..< count).map { index in
            Self.band(from: tile.minX, to: tile.maxX) { x in
                func height(_ line: CGFloat) -> CGFloat {
                    let y = (line + 0.5) / CGFloat(count)
                    return y - lift * Self.wing(x: (x - tile.minX) / tile.width, y: y)
                }
                let line = CGFloat(index)
                let half = 0.23 * (height(line + 0.5) - height(line - 0.5))
                return (
                    tile.minY + (height(line) - half) * tile.height,
                    tile.minY + (height(line) + half) * tile.height
                )
            }
        }
    }

    /// How far the wing lifts a point of the tile, everything from 0 to 1.
    private static func wing(x: CGFloat, y: CGFloat) -> CGFloat {
        let crest = 0.72 - 0.42 * y + 0.05 * sin(.pi * y)
        return 0.17 * bell(x - crest, x < crest ? 0.17 : 0.12) * bell(y - 0.56, 0.36)
    }

    private static func bell(_ distance: CGFloat, _ width: CGFloat) -> CGFloat {
        exp(-pow(distance / width, 2))
    }

    private static func band(
        from start: CGFloat, to end: CGFloat, edges: (CGFloat) -> (top: CGFloat, bottom: CGFloat)
    ) -> CGPath {
        let steps = 256
        let columns = (0 ... steps).map { step in
            let x = start + (end - start) * CGFloat(step) / CGFloat(steps)
            return (x: x, edges: edges(x))
        }
        let path = CGMutablePath()
        path.addLines(
            between: columns.map { CGPoint(x: $0.x, y: $0.edges.top) }
                + columns.reversed().map { CGPoint(x: $0.x, y: $0.edges.bottom) }
        )
        path.closeSubpath()
        return path
    }
}
