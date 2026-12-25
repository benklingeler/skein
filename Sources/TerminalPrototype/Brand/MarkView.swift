import AppKit
import SwiftUI

/// The mark in one color, standing still.
struct MarkShape: Shape {
    nonisolated func path(in rect: CGRect) -> Path {
        var path = Path()
        for wing in Mark.wings(in: rect) { path.addPath(Path(wing)) }
        return path
    }
}

/// The mark with its wings lighting up in turn. Core Animation runs it, so it costs the app no time.
struct FlyingMark: NSViewRepresentable {
    func makeNSView(context _: Context) -> NSView { FlyingMarkView() }
    func updateNSView(_: NSView, context _: Context) {}
}

private final class FlyingMarkView: NSView {
    private let wings = [CAShapeLayer(), CAShapeLayer()]

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for wing in wings { layer?.addSublayer(wing) }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        for wing in wings { wing.fillColor = Palette.text.cgColor }
    }

    override func layout() {
        super.layout()
        for (wing, path) in zip(wings, Mark.wings(in: bounds)) { wing.path = path }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        for (wing, opacity) in zip(wings, [(1, 0.25), (0.25, 1)]) {
            let beat = CABasicAnimation(keyPath: "opacity")
            (beat.fromValue, beat.toValue) = opacity
            beat.duration = 0.6
            beat.autoreverses = true
            beat.repeatCount = .infinity
            beat.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            beat.isRemovedOnCompletion = false
            wing.add(beat, forKey: "beat")
        }
    }
}
