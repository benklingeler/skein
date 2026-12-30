import AppKit
import SwiftUI

/// Shows what the app has to say about the line of one terminal, in a panel right below it that never takes the
/// keyboard: the completions of a word, or the hint about a question.
final class CompletionPopup {
    private static let distance: CGFloat = 4
    /// The shell reports a line right before it draws it.
    private static let drawingTime = Duration.milliseconds(40)

    private(set) var panel: NSPanel?
    private let session: TerminalSession
    private let menu: CompletionMenu
    private let question: CommandQuestion
    private var lostKeyboard: (any NSObjectProtocol)?
    /// The word on the screen, for the menu or the hint with this number.
    private var anchor: (subject: Subject, frame: CGRect)?
    private var announced = ""

    private enum Subject: Equatable {
        case menu(Int)
        case question(Int)
    }

    init(session: TerminalSession, shell: PaneShell) {
        self.session = session
        menu = shell.menu
        question = shell.question
        observe()
    }

    private func observe() {
        withObservationTracking {
            if menu.isOpen {
                showList(menu.completions, selected: menu.selected, number: menu.number)
            } else {
                showHint(question.state, number: question.number)
            }
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private func showList(_ completions: [Completion], selected: Int?, number: Int) {
        let list = CompletionList(completions: completions, selected: selected, width: CompletionList.width(for: completions)) {
            [menu] in menu.accept($0)
        }
        show(.list(list), size: list.size, for: .menu(number), typedCount: menu.typedCount)
        if let selected { announce("\(completions[selected].label), \(completions[selected].note)") }
    }

    private func showHint(_ state: CommandQuestion.State, number: Int) {
        guard state != .none else { return hide() }
        let subject = Subject.question(number)
        if anchor?.subject != subject, anchor?.subject != .question(-number) {
            // Looks for its place when the line is drawn. Until then the last hint stays.
            anchor = anchor.map { (.question(-number), $0.frame) } ?? (.question(-number), .null)
            Task { [weak self] in
                try? await Task.sleep(for: Self.drawingTime)
                guard let self, question.number == number, question.state != .none, !menu.isOpen else { return }
                show(state, for: subject)
            }
        } else if anchor?.subject == subject {
            show(state, for: subject)
        }
    }

    private func show(_ state: CommandQuestion.State, for subject: Subject) {
        let hint = QuestionHint(state: state)
        show(.hint(hint), size: hint.size, for: subject, typedCount: question.typedCount)
        announce(hint.text)
    }

    private func show(_ content: PopupContent, size: CGSize, for subject: Subject, typedCount: Int) {
        guard let window = session.view.window, !session.view.isHiddenOrHasHiddenAncestor,
              window.firstResponder === session.view
        else { return hide() }
        if anchor?.subject != subject {
            anchor = wordFrame(typedCount: typedCount, in: window).map { (subject, $0) }
        }
        guard let anchor else { return hide() }
        let panel = panel ?? makePanel(over: window)
        self.panel = panel
        (panel.contentView as? CompletionHostingView)?.rootView = content
        place(panel, size: size, inset: content.inset, at: anchor.frame, on: window.screen)
        if panel.parent == nil { panel.fadeIn(over: window) }
    }

    /// Where the word begins that this is about, on the screen.
    private func wordFrame(typedCount: Int, in window: NSWindow) -> CGRect? {
        guard var frame = session.cursorFrame else { return nil }
        frame.origin.x -= CGFloat(typedCount) * frame.width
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
        let content = CompletionHostingView(rootView: .hint(QuestionHint(state: .none)))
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
    private func place(_ panel: NSPanel, size: CGSize, inset: CGFloat, at word: CGRect, on screen: NSScreen?) {
        let area = screen?.visibleFrame ?? .infinite
        // The text stands right under what is typed.
        var origin = CGPoint(x: word.minX - inset, y: word.minY - Self.distance - size.height)
        if origin.y < area.minY { origin.y = word.maxY + Self.distance }
        origin.x = max(area.minX, min(origin.x, area.maxX - size.width))
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.invalidateShadow()
    }

    private func announce(_ text: String) {
        guard text != announced, NSWorkspace.shared.isVoiceOverEnabled, let window = session.view.window else { return }
        announced = text
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
            .announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    func hide() {
        anchor = nil
        announced = ""
        if let lostKeyboard { NotificationCenter.default.removeObserver(lostKeyboard) }
        lostKeyboard = nil
        panel?.fadeOut()
        panel = nil
    }
}

private enum PopupContent: View {
    case list(CompletionList)
    case hint(QuestionHint)

    /// From the edge to where the text begins.
    var inset: CGFloat {
        switch self {
        case .list: CompletionList.labelInset
        case .hint: QuestionHint.textInset
        }
    }

    var body: some View {
        switch self {
        case let .list(list): list
        case let .hint(hint): hint
        }
    }
}

/// One line or two about a question: who can answer it, that the answer is on its way, or what the command does.
struct QuestionHint: View {
    private static let font = NSFont.systemFont(ofSize: 12)
    private static let padding = CGSize(width: 10, height: 7)
    private static let iconWidth: CGFloat = 16
    private static let gap: CGFloat = 7
    private static let maximumTextWidth: CGFloat = 420
    static let textInset = padding.width + iconWidth + gap

    let state: CommandQuestion.State

    var text: String {
        switch state {
        case .none: ""
        case let .offered(assistant): "Say what you want to do. Tab lets \(assistant) write the command."
        case let .waiting(assistant): "\(assistant) is writing a command. Escape stops it."
        case let .answered(explanation): explanation.isEmpty ? "Return runs it." : explanation
        case let .failed(reason): reason
        }
    }

    private var textSize: CGSize {
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: Self.maximumTextWidth, height: 200), options: [.usesLineFragmentOrigin],
            attributes: [.font: Self.font]
        )
        return CGSize(width: bounds.width.rounded(.up) + 2, height: bounds.height.rounded(.up))
    }

    var size: CGSize {
        let text = textSize
        return CGSize(
            width: Self.textInset + text.width + Self.padding.width,
            height: max(text.height, Self.iconWidth) + 2 * Self.padding.height
        )
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Self.gap) {
            icon.frame(width: Self.iconWidth)
            Text(text)
                .font(Font(Self.font))
                .foregroundStyle(Color.brandText)
                .frame(width: textSize.width, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Self.padding.width)
        .frame(width: size.width, height: size.height, alignment: .leading)
        .background(Color.brandSelection, in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.brandLine) }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var icon: some View {
        switch state {
        case .waiting:
            ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 12, height: 12)
        case .none, .offered, .answered, .failed:
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(Color.brandMuted)
        }
    }

    private var symbol: String {
        switch state {
        case .failed: "exclamationmark.triangle"
        case .answered: "return"
        case .none, .offered, .waiting: "questionmark"
        }
    }
}

private final class CompletionPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The panel is never the key window, so its rows have to accept the first click.
private final class CompletionHostingView: NSHostingView<PopupContent> {
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
}

struct CompletionList: View {
    static let rowHeight: CGFloat = 24
    static let maximumRows = 8
    private static let padding: CGFloat = 5
    private static let iconWidth: CGFloat = 16
    private static let gap: CGFloat = 7
    private static let rowInset: CGFloat = 7
    private static let noteDistance: CGFloat = 11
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
        // The space between the two has a gap on each side, and rows keep it without a note too.
        let space = noteDistance + 2 * gap
        return max(180, labelInset + label + space + note + rowInset + padding + 4)
    }

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(completions.enumerated()), id: \.element.id) { index, completion in
                        row(completion, isSelected: index == selected)
                            .onTapGesture { accept(completion) }
                            .accessibilityAction { accept(completion) }
                    }
                }
                .padding(Self.padding)
            }
            .scrollIndicators(completions.count > Self.maximumRows ? .automatic : .never)
            .onChange(of: selected) { _, selected in
                if let selected { scroller.scrollTo(completions[selected].id) }
            }
            .onChange(of: completions.first?.id) {
                if !completions.isEmpty { scroller.scrollTo(completions[selected ?? 0].id, anchor: .top) }
            }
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
            Spacer(minLength: Self.noteDistance)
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
