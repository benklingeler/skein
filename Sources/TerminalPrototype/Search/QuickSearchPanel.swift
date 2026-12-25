import AppKit
import SwiftUI

/// Shows a search over the window and has the keyboard until something is chosen, or until another window takes it.
final class QuickSearchPanel {
    private(set) var panel: NSPanel?
    private(set) var search: QuickSearch?
    private var lostKeyboard: (any NSObjectProtocol)?
    private static let distance: CGFloat = 72

    func show(_ search: QuickSearch, over window: NSWindow) {
        self.search = search
        let isNew = panel == nil
        let panel = panel ?? makePanel(over: window)
        self.panel = panel
        // A new view for each search, so that its field starts empty.
        let view = QuickSearchView(search: search, choose: { [weak self] in self?.choose($0) }) { [weak self] in
            self?.close()
        }
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        panel.contentView = hosting
        place(panel, over: window)
        if isNew { panel.fadeIn(over: window) }
        panel.makeKey()
        observeSize(of: search, over: window)
    }

    func close() {
        guard let panel else { return }
        if let lostKeyboard { NotificationCenter.default.removeObserver(lostKeyboard) }
        (self.panel, search, lostKeyboard) = (nil, nil, nil)
        let parent = panel.parent
        let hadKeyboard = panel.isKeyWindow
        panel.fadeOut()
        if hadKeyboard { parent?.makeKey() }
    }

    private func choose(_ result: SearchResult) {
        switch result.choose() {
        case let .finish(action):
            close()
            action()
        case let .ask(next):
            if let window = panel?.parent { show(next, over: window) }
        }
    }

    private func makePanel(over window: NSWindow) -> NSPanel {
        let panel = KeyPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.appearance = window.effectiveAppearance
        // Stays while the user looks something up in another app.
        panel.hidesOnDeactivate = false
        lostKeyboard = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self, self.panel?.isKeyWindow == false { self.close() }
            }
        }
        return panel
    }

    private func observeSize(of search: QuickSearch, over window: NSWindow) {
        withObservationTracking {
            _ = search.results.count
        } onChange: { [weak self, weak window, weak search] in
            Task { @MainActor in
                guard let self, let window, let search, self.search === search, let panel = self.panel else { return }
                self.place(panel, over: window)
                self.observeSize(of: search, over: window)
            }
        }
    }

    /// In the middle of the window. The upper edge stays where it is while the list grows and shrinks.
    private func place(_ panel: NSPanel, over window: NSWindow) {
        guard let search else { return }
        let frame = window.frame
        let distance = min(Self.distance, frame.height / 8)
        let size = CGSize(
            width: min(QuickSearchView.width, frame.width - 32),
            height: min(QuickSearchView.height(of: search), frame.height - distance - 16)
        )
        panel.setFrame(
            CGRect(x: (frame.midX - size.width / 2).rounded(), y: frame.maxY - distance - size.height,
                   width: size.width, height: size.height),
            display: true
        )
        panel.invalidateShadow()
    }
}

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

struct QuickSearchView: View {
    static let width: CGFloat = 620
    private static let fieldHeight: CGFloat = 46
    private static let rowHeight: CGFloat = 30
    private static let hintHeight: CGFloat = 28
    private static let padding: CGFloat = 6
    private static let maximumRows = 11

    static func height(of search: QuickSearch) -> CGFloat {
        let rows = max(1, min(search.results.count, maximumRows))
        return fieldHeight + CGFloat(rows) * rowHeight + 2 * padding + hintHeight + 2
    }

    let search: QuickSearch
    let choose: (SearchResult) -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 14)).foregroundStyle(Color.brandMuted)
                QuickSearchField(search: search, choose: choose, close: close)
            }
            .padding(.horizontal, 14)
            .frame(height: Self.fieldHeight)
            line
            if search.results.isEmpty {
                Text(search.empty(search.text))
                    .foregroundStyle(Color.brandMuted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list
            }
            line
            Text(search.hint)
                .font(.system(size: 11))
                .foregroundStyle(Color.brandMuted)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: Self.hintHeight)
        }
        .foregroundStyle(Color.brandText)
        .background(Color.brandSelection, in: .rect(cornerRadius: 10))
        .clipShape(.rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.brandLine) }
    }

    private var line: some View { Rectangle().fill(Color.brandHighlight).frame(height: 1) }

    private var list: some View {
        ScrollViewReader { scroller in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(search.results.enumerated()), id: \.element.id) { index, result in
                        QuickSearchRow(result: result, isSelected: index == search.selected) { choose(result) }
                            .frame(height: Self.rowHeight)
                    }
                }
                .padding(Self.padding)
            }
            .scrollIndicators(search.results.count > Self.maximumRows ? .automatic : .never)
            .onChange(of: search.selectedResult?.id) { _, selected in
                if let selected { scroller.scrollTo(selected) }
            }
            .onChange(of: search.text) {
                if let first = search.results.first { scroller.scrollTo(first.id, anchor: .top) }
            }
        }
    }
}

private struct QuickSearchRow: View {
    let result: SearchResult
    let isSelected: Bool
    let choose: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 9) {
                Image(systemName: result.symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.brandMuted)
                    .frame(width: 18)
                Text(result.title)
                    .font(result.isCode ? .system(size: 12, design: .monospaced) : .system(size: 13))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)
                Text(result.note)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.brandMuted)
                    .lineLimit(1)
                    .frame(minWidth: noteWidth, alignment: .leading)
                Spacer(minLength: 0)
                if !result.shortcut.isEmpty {
                    Text(result.shortcut).font(.system(size: 12)).foregroundStyle(Color.brandMuted).fixedSize()
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(background, in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .help(result.isCode ? result.title : "")
        .accessibilityLabel([result.title, result.note, result.shortcut].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// What a long title leaves for the note, so that it can still be read.
    private var noteWidth: CGFloat {
        let width = (result.note as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11)]).width
        return min(width.rounded(.up) + 1, 150)
    }

    private var background: Color {
        isSelected ? .brandHighlight : isHovered ? .brandText.opacity(0.06) : .clear
    }
}

private struct QuickSearchField: NSViewRepresentable {
    let search: QuickSearch
    let choose: (SearchResult) -> Void
    let close: () -> Void

    func makeNSView(context: Context) -> KeyboardField {
        let field = KeyboardField(string: search.text)
        field.placeholderString = search.prompt
        field.setAccessibilityLabel(search.prompt)
        field.font = .systemFont(ofSize: 16)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: KeyboardField, context _: Context) {
        // An accent that waits for its letter is only in the field.
        let isComposing = (field.currentEditor() as? NSTextView)?.hasMarkedText() == true
        if !isComposing, field.stringValue != search.text { field.stringValue = search.text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(search: search, choose: choose, close: close) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        private let search: QuickSearch
        private let choose: (SearchResult) -> Void
        private let close: () -> Void

        init(search: QuickSearch, choose: @escaping (SearchResult) -> Void, close: @escaping () -> Void) {
            self.search = search
            self.choose = choose
            self.close = close
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { search.text = field.stringValue }
        }

        func control(_: NSControl, textView _: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline):
                if let result = search.selectedResult { choose(result) }
            case #selector(NSResponder.moveDown), #selector(NSResponder.insertTab):
                search.move(by: 1)
            case #selector(NSResponder.moveUp), #selector(NSResponder.insertBacktab):
                search.move(by: -1)
            case #selector(NSResponder.cancelOperation):
                close()
            case #selector(NSResponder.deleteToBeginningOfLine) where search.remove != nil:
                search.removeSelected()
            default:
                return false
            }
            return true
        }
    }
}
