import AppKit
import SwiftUI

/// Shows the completions of one terminal right at the word they complete, in a panel that never takes the keyboard.
final class CompletionPopup {
    private static let distance: CGFloat = 4

    private(set) var panel: NSPanel?
    private let session: TerminalSession
    private let menu: CompletionMenu
    private var lostKeyboard: (any NSObjectProtocol)?
    /// The word on the screen, for the menu with this number.
    private var anchor: (number: Int, frame: CGRect)?

    init(session: TerminalSession, menu: CompletionMenu) {
        self.session = session
        self.menu = menu
        observe()
    }

    private func observe() {
        withObservationTracking {
            update(menu.completions, selected: menu.selected, number: menu.number)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private func update(_ completions: [Completion], selected: Int?, number: Int) {
        guard !completions.isEmpty, let window = session.view.window, !session.view.isHiddenOrHasHiddenAncestor,
              window.firstResponder === session.view
        else { return hide() }
        if anchor?.number != number { anchor = wordFrame(in: window).map { (number, $0) } }
        guard let anchor else { return hide() }
        let list = CompletionList(completions: completions, selected: selected, width: CompletionList.width(for: completions)) {
            [menu] in menu.accept($0)
        }
        let panel = panel ?? makePanel(over: window)
        self.panel = panel
        (panel.contentView as? CompletionHostingView)?.rootView = list
        place(panel, size: list.size, at: anchor.frame, on: window.screen)
        if panel.parent == nil { window.addChildWindow(panel, ordered: .above) }
        if let selected { announce(completions[selected], in: window) }
    }

    /// Where the word begins that the menu completes, on the screen.
    private func wordFrame(in window: NSWindow) -> CGRect? {
        guard var frame = session.cursorFrame else { return nil }
        frame.origin.x -= CGFloat(menu.typedCount) * frame.width
        frame.origin.x = max(frame.origin.x, 0)
        return window.convertToScreen(session.view.convert(frame, to: nil))
    }

    private func makePanel(over window: NSWindow) -> NSPanel {
        let panel = CompletionPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = true
        panel.appearance = window.effectiveAppearance
        let content = CompletionHostingView(rootView: CompletionList(completions: [], selected: nil, width: 0) { _ in })
        content.sizingOptions = []
        content.safeAreaRegions = []
        panel.contentView = content
        lostKeyboard = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.menu.close() }
        }
        return panel
    }

    /// Below the word, or above it at the lower end of the screen.
    private func place(_ panel: NSPanel, size: CGSize, at word: CGRect, on screen: NSScreen?) {
        let area = screen?.visibleFrame ?? .infinite
        // The labels stand right under what is typed.
        var origin = CGPoint(x: word.minX - CompletionList.labelInset, y: word.minY - Self.distance - size.height)
        if origin.y < area.minY { origin.y = word.maxY + Self.distance }
        origin.x = max(area.minX, min(origin.x, area.maxX - size.width))
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.invalidateShadow()
    }

    private func announce(_ completion: Completion, in window: NSWindow) {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
            .announcement: "\(completion.label), \(completion.note)",
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    func hide() {
        anchor = nil
        if let lostKeyboard { NotificationCenter.default.removeObserver(lostKeyboard) }
        lostKeyboard = nil
        guard let panel else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        self.panel = nil
    }
}

private final class CompletionPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The panel is never the key window, so its rows have to accept the first click.
private final class CompletionHostingView: NSHostingView<CompletionList> {
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
}

struct CompletionList: View {
    static let rowHeight: CGFloat = 24
    static let maximumRows = 8
    private static let padding: CGFloat = 5
    private static let iconWidth: CGFloat = 16
    private static let gap: CGFloat = 7
    private static let rowInset: CGFloat = 7
    private static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    private static let noteFont = NSFont.systemFont(ofSize: 11)
    /// From the edge of the menu to the labels.
    static let labelInset = padding + rowInset + iconWidth + gap

    let completions: [Completion]
    let selected: Int?
    let width: CGFloat
    let accept: (Completion) -> Void

    var size: CGSize {
        CGSize(
            width: width, height: CGFloat(min(completions.count, Self.maximumRows)) * Self.rowHeight + 2 * Self.padding
        )
    }

    /// Wide enough for the longest of the first rows, within limits.
    static func width(for completions: [Completion]) -> CGFloat {
        func width(_ text: String, _ font: NSFont) -> CGFloat {
            (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
        }
        let rows = completions.prefix(50)
        let label = min(rows.map { width($0.label, font) }.max() ?? 0, 320)
        let note = min(rows.map { width($0.note, noteFont) }.max() ?? 0, 280)
        return max(180, labelInset + label + (note > 0 ? 18 + note : 0) + rowInset + padding + 4)
    }

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(completions.enumerated()), id: \.element.id) { index, completion in
                        row(completion, isSelected: index == selected)
                            .id(index)
                            .onTapGesture { accept(completion) }
                    }
                }
                .padding(Self.padding)
            }
            .scrollIndicators(completions.count > Self.maximumRows ? .automatic : .never)
            .onChange(of: selected) { _, selected in
                if let selected { scroller.scrollTo(selected) }
            }
            .onChange(of: completions.first?.id) { scroller.scrollTo(selected ?? 0, anchor: .top) }
        }
        .frame(width: width)
        .background(Color.brandSelection, in: .rect(cornerRadius: 8))
        .clipShape(.rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.brandLine) }
    }

    private func row(_ completion: Completion, isSelected: Bool) -> some View {
        HStack(spacing: Self.gap) {
            Image(systemName: completion.kind.symbol)
                .font(.system(size: 11))
                .foregroundStyle(Color.brandMuted)
                .frame(width: Self.iconWidth)
            Text(completion.label)
                .font(Font(Self.font))
                .foregroundStyle(Color.brandText)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            Spacer(minLength: 11)
            Text(completion.note)
                .font(Font(Self.noteFont))
                .foregroundStyle(Color.brandMuted)
                .lineLimit(1)
        }
        .padding(.horizontal, Self.rowInset)
        .frame(height: Self.rowHeight)
        .background(isSelected ? Color.brandHighlight : .clear, in: .rect(cornerRadius: 5))
        .contentShape(.rect)
        .help(completion.note)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

private extension Completion.Kind {
    var symbol: String {
        switch self {
        case .file: "doc"
        case .folder: "folder"
        case .option: "minus"
        case .command: "terminal"
        case .value: "chevron.right"
        }
    }
}
