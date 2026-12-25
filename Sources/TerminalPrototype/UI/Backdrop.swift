import AppKit

/// Holds the content of a window and, while the window is translucent, what is behind it: the blurred desktop under
/// the color of the frame.
final class BackdropController: NSViewController {
    /// How much of the frame covers the blur. Nil for a solid window, which draws its own background.
    var frameOpacity: Double? {
        didSet {
            blur.isHidden = frameOpacity == nil
            tint.opacity = frameOpacity ?? 1
        }
    }

    private let blur = NSVisualEffectView()
    private let tint = FrameTint()

    init(content: NSViewController) {
        super.init(nibName: nil, bundle: nil)
        view = NSView(frame: content.view.frame)
        blur.material = .underWindowBackground
        blur.blendingMode = .behindWindow
        // Another window in front does not change how this one looks.
        blur.state = .active
        blur.isHidden = true
        blur.addSubview(tint)
        view.addSubview(blur)
        addChild(content)
        view.addSubview(content.view)
        for subview in [blur, tint, content.view] {
            subview.frame = view.bounds
            subview.autoresizingMask = [.width, .height]
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("not used") }
}

private final class FrameTint: NSView {
    var opacity = 1.0 {
        didSet { if opacity != oldValue { needsDisplay = true } }
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = Palette.frame.withAlphaComponent(opacity).cgColor
    }
}
