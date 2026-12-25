import CoreGraphics

/// The brand mark: two wings that form a shell prompt. The app and its icon both draw it from here.
nonisolated enum Mark {
    /// The upper wing, then the lower one, which carries the accent color in the logo.
    static func wings(in rect: CGRect) -> [CGPath] {
        let unit = min(rect.width, rect.height) / 100
        let corner = 2 * unit
        let upper: [(x: CGFloat, y: CGFloat)] = [(-39, -48), (-7, -48), (39, -5.5), (7, -5.5)]
        return [1, -1].map { side in
            let path = CGMutablePath()
            path.addLines(between: upper.map {
                CGPoint(x: rect.midX + $0.x * unit, y: rect.midY + $0.y * unit * side)
            })
            path.closeSubpath()
            return path.union(path.copy(
                strokingWithWidth: 2 * corner, lineCap: .round, lineJoin: .round, miterLimit: 1
            ))
        }
    }
}
