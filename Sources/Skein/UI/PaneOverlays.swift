import AppKit
import SwiftUI

/// A view over a terminal that leaves the mouse to it.
final class OverlayHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_: NSPoint) -> NSView? { nil }
}

/// How far the program is, as a line at the upper edge of its terminal.
struct ProgressLine: View {
    static let height: CGFloat = 3

    let pane: Pane
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // An agent shows in the sidebar what it does.
        let progress = pane.agent == nil ? pane.session.display.progress : nil
        ZStack(alignment: .leading) {
            if let progress {
                if progress.fraction == nil, progress.state == .running, !reduceMotion {
                    Runner(color: color(progress))
                } else {
                    GeometryReader { geometry in
                        color(progress).frame(width: geometry.size.width * (progress.fraction ?? 1))
                    }
                    .moves(with: progress.fraction)
                }
            }
        }
        .frame(height: Self.height)
        .transition(.opacity)
        .fades(with: progress?.state)
        .accessibilityElement()
        .accessibilityLabel(progress.map { "Progress: \($0.label)" } ?? "")
        .accessibilityHidden(progress == nil)
    }

    private func color(_ progress: TerminalDisplay.Progress) -> Color {
        switch progress.state {
        case .running: .brandText.opacity(0.7)
        case .paused: .brandMuted.opacity(0.7)
        case .failed: .brandCoral
        }
    }

    /// For a program that does not know how far it is.
    private struct Runner: View {
        let color: Color
        private static let duration = 1.6

        var body: some View {
            TimelineView(.animation) { context in
                GeometryReader { geometry in
                    let part = geometry.size.width / 4
                    let time = context.date.timeIntervalSinceReferenceDate
                        .truncatingRemainder(dividingBy: Self.duration) / Self.duration
                    color.frame(width: part).offset(x: (geometry.size.width + part) * time - part)
                }
            }
            .clipped()
        }
    }
}

extension TerminalDisplay.Progress {
    var label: String {
        let percent = fraction.map { "\(Int(($0 * 100).rounded()))%" }
        return switch state {
        case .running: percent ?? "Running"
        case .paused: percent.map { "Paused at \($0)" } ?? "Paused"
        case .failed: percent.map { "Failed at \($0)" } ?? "Failed"
        }
    }
}

/// Where the link under the pointer leads.
struct LinkHint: View {
    static let height: CGFloat = 24

    let display: TerminalDisplay

    var body: some View {
        ZStack(alignment: .leading) {
            if let link = display.link {
                Text(link)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.brandText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 8)
                    .frame(height: Self.height)
                    .background(Color.brandSelection, in: .rect(cornerRadius: 6))
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.brandLine) }
                    .transition(.opacity)
            }
        }
        .fades(with: display.link == nil)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }
}

/// Shows while the output moves and while the pointer is at the right edge. It lies in the space beside the text.
final class PaneScrollbar: NSView {
    static let width: CGFloat = 12
    private static let knobWidth: CGFloat = 6
    private static let minimumKnob: CGFloat = 28
    private static let stay: Duration = .seconds(1)

    private let session: TerminalSession
    private let knob = CALayer()
    private var scroll = TerminalDisplay.Scroll()
    private var isHovered = false
    /// How far below the upper end of the knob the pointer took it.
    private var grip: CGFloat?
    private var hiding: Task<Void, Never>?

    init(session: TerminalSession) {
        self.session = session
        super.init(frame: .zero)
        wantsLayer = true
        knob.cornerRadius = Self.knobWidth / 2
        knob.opacity = 0
        layer?.addSublayer(knob)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self
        ))
        observe()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    /// Without anything to scroll, a click at the edge is one into the terminal.
    override func hitTest(_ point: NSPoint) -> NSView? { scroll.isPossible ? super.hitTest(point) : nil }

    override func resetCursorRects() {
        if scroll.isPossible { addCursorRect(bounds, cursor: .arrow) }
    }

    private func observe() {
        withObservationTracking {
            update(to: session.display.scroll)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private func update(to scroll: TerminalDisplay.Scroll) {
        let old = self.scroll
        self.scroll = scroll
        if old.isPossible != scroll.isPossible { window?.invalidateCursorRects(for: self) }
        placeKnob()
        // New lines at the end move nothing that the user looks at.
        if old.visible > 0, old.below != scroll.below { flash() }
        if !scroll.isPossible { showKnob(false) }
    }

    /// The knob between the ends of the bar.
    static func knob(for scroll: TerminalDisplay.Scroll, height: CGFloat) -> (y: CGFloat, height: CGFloat) {
        guard scroll.isPossible, height > 0 else { return (0, 0) }
        let length = min(height, max(minimumKnob, height * CGFloat(scroll.visible) / CGFloat(scroll.total)))
        let share = CGFloat(scroll.offset) / CGFloat(scroll.total - scroll.visible)
        return ((height - length) * min(max(share, 0), 1), length)
    }

    /// The first visible row when the knob is at a height.
    static func row(for scroll: TerminalDisplay.Scroll, knobAt y: CGFloat, height: CGFloat) -> Int {
        let way = height - knob(for: scroll, height: height).height
        guard scroll.isPossible, way > 0 else { return 0 }
        return Int((min(max(y / way, 0), 1) * CGFloat(scroll.total - scroll.visible)).rounded())
    }

    private var track: CGRect { bounds.insetBy(dx: 0, dy: 4) }

    private func placeKnob() {
        let place = Self.knob(for: scroll, height: track.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        knob.frame = CGRect(
            x: (bounds.width - Self.knobWidth) / 2, y: track.minY + place.y, width: Self.knobWidth, height: place.height
        )
        CATransaction.commit()
    }

    private func flash() {
        showKnob(true)
        hiding?.cancel()
        guard !isHovered, grip == nil, NSScroller.preferredScrollerStyle == .overlay else { return }
        hiding = Task { [weak self] in
            try? await Task.sleep(for: Self.stay)
            if !Task.isCancelled { self?.showKnob(false) }
        }
    }

    private func showKnob(_ isShown: Bool) {
        // Some people let macOS always show scroll bars.
        let isShown = scroll.isPossible && (isShown || NSScroller.preferredScrollerStyle == .legacy)
        CATransaction.begin()
        CATransaction.setAnimationDuration(Motion.isReduced ? 0 : Motion.fade)
        knob.opacity = isShown ? (isHovered || grip != nil ? 0.8 : 0.5) : 0
        CATransaction.commit()
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        knob.backgroundColor = Palette.mutedText.cgColor
    }

    override func layout() {
        super.layout()
        placeKnob()
    }

    override func mouseEntered(with _: NSEvent) {
        isHovered = true
        flash()
    }

    override func mouseExited(with _: NSEvent) {
        isHovered = false
        flash()
    }

    override func mouseDown(with event: NSEvent) {
        let y = convert(event.locationInWindow, from: nil).y - track.minY
        let place = Self.knob(for: scroll, height: track.height)
        // A click beside the knob brings its middle there.
        grip = (place.y ... place.y + place.height).contains(y) ? y - place.y : place.height / 2
        drag(to: y)
    }

    override func mouseDragged(with event: NSEvent) {
        drag(to: convert(event.locationInWindow, from: nil).y - track.minY)
    }

    override func mouseUp(with _: NSEvent) {
        grip = nil
        flash()
    }

    private func drag(to y: CGFloat) {
        guard let grip else { return }
        let row = Self.row(for: scroll, knobAt: y - grip, height: track.height)
        if row != scroll.offset { session.scroll(toRow: row) }
    }
}
