import AppKit
import SwiftUI

/// Shows a repository above the lower right corner of a window, until the keyboard goes somewhere else.
final class GitPanel {
    private(set) var panel: KeyPanel?
    private(set) var model: GitPanelModel?
    var onChange: () -> Void = {}

    /// Whether the bar is below it.
    private var isAboveBar = true
    private var resizing: (any NSObjectProtocol)?
    /// The click that took the keyboard away, and with it the panel. It can be the one on the button that opened it.
    private var closing: (click: Int, page: GitPanelModel.Page)?

    /// Where the panel lies on the screen, and how it divides its width.
    struct Place: Equatable {
        let frame: CGRect
        let columns: GitPanelModel.Columns
    }

    /// The list keeps its place at the right end. A file or commit opens left of it, as far as there is room.
    static func place(in area: CGRect, isAboveBar: Bool, hasDetail: Bool) -> Place {
        let gap = PaneAreaView.gap
        let bottom = isAboveBar ? GitBar.height + gap / 2 : gap
        var columns = GitPanelModel.Columns()
        let room = area.width - 2 * gap
        columns.list = min(columns.list, room)
        columns.isNarrow = room - columns.list < 360
        columns.detail = columns.isNarrow ? min(room, 720) : min(680, room - columns.list - 1)
        let width = !hasDetail ? columns.list : columns.isNarrow ? columns.detail : columns.list + 1 + columns.detail
        // Always completely below the title.
        let height = min(max(560, area.height * 0.7), area.height - bottom - gap)
        return Place(
            frame: CGRect(x: area.maxX - gap - width, y: area.minY + bottom, width: width, height: height), columns: columns
        )
    }

    // MARK: - Opening

    /// Opens a page, goes to it, or closes the panel if the page is open already.
    func toggle(
        _ page: GitPanelModel.Page, of repository: GitRepository, over window: NSWindow, isAboveBar: Bool,
        actions: GitPanelActions
    ) {
        let closing = closing
        self.closing = nil
        if let model, model.repository === repository {
            if model.page == page { close() } else { model.page = page }
        } else if closing == nil || closing?.click != Self.click || closing?.page != page {
            show(page, of: repository, over: window, isAboveBar: isAboveBar, actions: actions)
        }
    }

    func show(
        _ page: GitPanelModel.Page, of repository: GitRepository, over window: NSWindow, isAboveBar: Bool,
        actions: GitPanelActions
    ) {
        close()
        let model = GitPanelModel(repository: repository, page: page)
        let panel = KeyPanel("Git in \(repository.name)", over: window) { [weak self] in
            guard let self else { return }
            closing = Self.click.map { ($0, model.page) }
            close()
        }
        panel.onKey = { [weak self] in self?.takes($0) ?? false }
        (self.model, self.panel, self.isAboveBar) = (model, panel, isAboveBar)
        let hosting = NSHostingView(rootView: GitPanelView(model: model, actions: actions, isAlone: !isAboveBar))
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        panel.contentView = hosting
        place(over: window)
        panel.fadeIn(over: window)
        panel.makeKey()
        resizing = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: window, queue: .main
        ) { [weak self, weak window] _ in
            MainActor.assumeIsolated { if let window { self?.place(over: window) } }
        }
        follow(model)
        onChange()
    }

    func close() {
        guard let panel else { return }
        if let resizing { NotificationCenter.default.removeObserver(resizing) }
        (self.panel, model, resizing) = (nil, nil, nil)
        panel.dismiss()
        onChange()
    }

    /// The number that a click has from the moment the button goes down until it is up again.
    private static var click: Int? {
        NSApp.currentEvent.flatMap { [.leftMouseDown, .leftMouseUp].contains($0.type) ? $0.eventNumber : nil }
    }

    // MARK: - Place

    private func follow(_ model: GitPanelModel) {
        withObservationTracking { _ = model.hasDetail } onChange: { [weak self, weak model] in
            Task { @MainActor in
                guard let self, let model, self.model === model, let window = self.panel?.parent else { return }
                self.place(over: window, glides: true)
                self.follow(model)
            }
        }
    }

    private func place(over window: NSWindow, glides: Bool = false) {
        guard let panel, let model else { return }
        let area = window.convertToScreen(window.contentLayoutRect)
        let place = Self.place(in: area, isAboveBar: isAboveBar, hasDetail: model.hasDetail)
        if model.columns != place.columns { model.columns = place.columns }
        guard glides else {
            panel.setFrame(place.frame, display: true)
            return panel.invalidateShadow()
        }
        Motion.run(Motion.move) {
            panel.animator().setFrame(place.frame, display: true)
        } then: {
            panel.invalidateShadow()
        }
    }

    // MARK: - Keys

    private func takes(_ event: NSEvent) -> Bool {
        guard let model else { return false }
        switch (event.keyCode, event.modifierFlags.intersection([.command, .control, .option, .shift])) {
        case (Key.escape, []): if !model.goBack() { close() }
        case (Key.down, []): return model.move(by: 1)
        case (Key.up, []): return model.move(by: -1)
        case (Key.down, .command), (Key.up, .command):
            // In a text they go to its start or end. The menu would go through the commands of the terminal.
            guard let text = panel?.firstResponder as? NSTextView else { return false }
            text.keyDown(with: event)
        case (Key.tab, .control): model.turnPage(by: 1)
        case (Key.tab, [.control, .shift]): model.turnPage(by: -1)
        case (_, .command) where event.charactersIgnoringModifiers == "w": close()
        default: return false
        }
        return true
    }

    private enum Key {
        static let (tab, escape, down, up): (UInt16, UInt16, UInt16, UInt16) = (48, 53, 125, 126)
    }
}
