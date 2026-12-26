import Observation
import SwiftUI

/// The command whose output fills the terminal while the user reads it further up.
@Observable
final class PinnedCommand {
    private(set) var command: String?
    /// How it ended. Nil while it runs.
    private(set) var record: CommandRecord?

    @ObservationIgnored private let pane: Pane
    /// What the last search depended on.
    @ObservationIgnored private var searched: Place?
    @ObservationIgnored private var search: Task<Void, Never>?

    private struct Place: Equatable {
        let row: Int
        /// The shell can tell a command after its output is here.
        let commands: Int
        let prompts: Int
        /// The result comes when the command ends.
        let end: Date?
    }

    private var place: Place {
        Place(
            row: pane.session.display.scroll.offset, commands: pane.shell.commands.count,
            prompts: pane.shell.prompts.count, end: pane.shell.last?.record.date
        )
    }

    init(pane: Pane) {
        self.pane = pane
        observe()
    }

    func goToCommand() {
        pane.session.perform(.previousPrompt)
    }

    private func observe() {
        withObservationTracking {
            update()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private func update() {
        let scroll = pane.session.display.scroll
        // At the end, the title of the window names the command. An agent is one long command.
        guard pane.settings.pinsCommand, pane.agent == nil, scroll.isPossible, scroll.below > 0, scroll.offset > 0 else {
            search?.cancel()
            search = nil
            searched = nil
            return show(nil)
        }
        // More output at the end changes nothing at the top.
        if place != searched { searchSoon() }
    }

    /// Not for each row while the user scrolls.
    private func searchSoon() {
        guard search == nil else { return }
        search = Task { [weak self] in
            // Until the program adds no line in the middle of the reading.
            while true {
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled, let self else { return }
                // The bar lies on two rows, and a prompt can have more than one.
                guard let above = pane.session.textAbove(next: 3) else { continue }
                search = nil
                searched = place
                let shell = pane.shell
                let command = CommandOutput.command(
                    above: above.text, next: above.next, prompts: shell.prompts, commands: shell.commands
                )
                return show(command, record: command.flatMap {
                    let runs = CommandOutput.count(of: $0, in: above.below, prompts: shell.prompts)
                    return shell.record(of: $0, runsAfter: runs)
                })
            }
        }
    }

    private func show(_ command: String?, record: CommandRecord? = nil) {
        if command != self.command { self.command = command }
        if record != self.record { self.record = record }
    }
}

struct PinnedCommandBar: View {
    static let height: CGFloat = 28

    let pinned: PinnedCommand
    @State private var isHovered = false

    var body: some View {
        ZStack {
            if let command = pinned.command {
                Button(action: pinned.goToCommand) {
                    HStack(spacing: 8) {
                        Text(command)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Color.brandText)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 0)
                        if let record = pinned.record, let result = record.shortResult {
                            HStack(spacing: 4) {
                                if record.hasFailed { Image(systemName: "exclamationmark.triangle") }
                                Text(result)
                            }
                            .font(.system(size: 11))
                            .foregroundStyle(Color.brandMuted)
                            .fixedSize()
                        }
                        Image(systemName: "arrow.up")
                            .font(.system(size: 11))
                            .foregroundStyle(isHovered ? Color.brandText : .brandMuted)
                    }
                    .padding(.horizontal, 10)
                    .frame(maxHeight: .infinity)
                    .background(Color.brandSelection, in: .rect(cornerRadius: 8))
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.brandLine) }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .focusable(false)
                .onHover { isHovered = $0 }
                .help("Go to this command")
                .accessibilityLabel(["Go to the command \(command)", pinned.record?.result].compactMap(\.self).joined(separator: ", "))
                .transition(.opacity)
            }
        }
        .fades(with: pinned.command == nil)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Takes the mouse only while there is a command to click.
final class PinnedCommandView: NSHostingView<PinnedCommandBar> {
    private let pinned: PinnedCommand

    init(pinned: PinnedCommand) {
        self.pinned = pinned
        super.init(rootView: PinnedCommandBar(pinned: pinned))
        sizingOptions = []
        safeAreaRegions = []
    }

    @available(*, unavailable)
    required init(rootView _: PinnedCommandBar) { fatalError("not used") }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { pinned.command == nil ? nil : super.hitTest(point) }
}
