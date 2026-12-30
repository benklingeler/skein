import AppKit
import SwiftUI

/// How the window gets from one state to the next, see BRAND.md. With reduced motion, the new state shows at once.
enum Motion {
    /// For what changes in its place.
    static let fade = 0.12
    /// For what changes its place.
    static let move = 0.2

    static var isReduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Runs changes of animator proxies. They start fast and slow down.
    static func run(_ duration: TimeInterval, _ changes: () -> Void, then end: (@MainActor @Sendable () -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = isReduced ? 0 : duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            changes()
        }, completionHandler: { MainActor.assumeIsolated { end?() } })
    }
}

extension View {
    /// Fades what changes in its place together with a value.
    func fades(with value: some Equatable) -> some View {
        modifier(Animated(animation: .easeOut(duration: Motion.fade), value: value))
    }

    /// Moves what changes its place together with a value.
    func moves(with value: some Equatable) -> some View {
        modifier(Animated(animation: .snappy(duration: Motion.move), value: value))
    }
}

private struct Animated<Value: Equatable>: ViewModifier {
    let animation: Animation
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

extension NSView {
    /// Fades the view over what takes its place. It stays in the window until the end takes it out, but gets no more keys.
    func fadeOut(then end: @escaping @MainActor @Sendable () -> Void) {
        if let window, (window.firstResponder as? NSView)?.isDescendant(of: self) == true {
            window.makeFirstResponder(nil)
        }
        layer?.zPosition = 1
        Motion.run(Motion.fade, { animator().alphaValue = 0 }, then: end)
    }

    /// Takes back a fade, also one that is still running.
    func endFade() {
        layer?.zPosition = 0
        Motion.run(0) { animator().alphaValue = 1 }
    }

    /// Draws the view on its way from an old frame to the one it has. Only the drawing moves: the view has its new
    /// size from the start, so a terminal tells its shell about it once and not with every picture.
    func glide(from old: CGRect) {
        guard !Motion.isReduced, old != frame, let layer else { return }
        let size = CGSize(width: old.width - frame.width, height: old.height - frame.height)
        let position = CGPoint(
            x: old.minX - frame.minX + size.width * layer.anchorPoint.x,
            y: old.minY - frame.minY + size.height * layer.anchorPoint.y
        )
        layer.addGlide("position", from: NSValue(point: position), to: NSValue(point: .zero))
        layer.addGlide("bounds.size", from: NSValue(size: size), to: NSValue(size: .zero))
    }
}

/// Holds a view that glides when the layout around it changes.
final class GlidingView: NSView {
    private var start: CGRect?

    /// Call it right before the change. The next layout starts the glide.
    func rememberPlace() {
        start = convert(bounds, to: nil)
    }

    override func layout() {
        super.layout()
        guard let start, let superview else { return }
        self.start = nil
        glide(from: superview.convert(start, from: nil))
    }
}

extension NSWindow {
    /// Shows a panel over its parent.
    func fadeIn(over parent: NSWindow) {
        if !Motion.isReduced { alphaValue = 0 }
        level = parent.level
        parent.addChildWindow(self, ordered: .above)
        Motion.run(Motion.fade) { animator().alphaValue = 1 }
    }

    /// Takes a panel off its parent. Its content goes too, which ends what runs in it.
    func fadeOut() {
        ignoresMouseEvents = true
        Motion.run(Motion.fade) {
            animator().alphaValue = 0
        } then: { [self] in
            parent?.removeChildWindow(self)
            orderOut(nil)
            contentView = nil
        }
    }
}

private extension CALayer {
    /// Adds the way that is left to the value, so a glide that starts during another one goes on from there.
    func addGlide(_ keyPath: String, from start: NSValue, to end: NSValue) {
        let glide = CABasicAnimation(keyPath: keyPath)
        glide.isAdditive = true
        glide.fromValue = start
        glide.toValue = end
        glide.duration = Motion.move
        glide.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
        add(glide, forKey: nil)
    }
}
