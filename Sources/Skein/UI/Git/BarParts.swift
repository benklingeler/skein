import SwiftUI

/// An entry of the bar, with its area drawn under the pointer.
struct BarButton<Label: View>: View {
    static var padding: CGFloat { 6 }

    let help: String
    let action: () -> Void
    @ViewBuilder let label: Label
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) { label }
                .padding(.horizontal, Self.padding)
                .frame(height: 22)
                .background(Color.brandText.opacity(isHovered ? 0.08 : 0), in: .rect(cornerRadius: 6))
                .contentShape(.rect)
                .fades(with: isHovered)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Opens a menu above or below itself, wherever there is room.
struct MenuButton<Label: View>: View {
    let menu: () -> NSMenu
    /// Gets the action that opens the menu.
    @ViewBuilder let label: (@escaping () -> Void) -> Label
    @State private var place = Place()

    final class Place {
        weak var view: NSView?
    }

    var body: some View {
        label(open).background(Anchor(place: place))
    }

    private func open() {
        guard let view = place.view, let window = view.window else { return }
        let menu = menu()
        let frame = window.convertToScreen(view.convert(view.bounds, to: nil))
        let isLow = frame.minY - menu.size.height < window.screen?.visibleFrame.minY ?? 0 || frame.midY < window.frame.midY
        let distance: CGFloat = 4
        menu.popUp(positioning: nil, at: NSPoint(
            x: 0, y: isLow ? view.bounds.height + distance + menu.size.height : -distance
        ), in: view)
    }

    private struct Anchor: NSViewRepresentable {
        let place: Place

        func makeNSView(context _: Context) -> NSView {
            let view = NSView()
            place.view = view
            return view
        }

        func updateNSView(_: NSView, context _: Context) {}
    }
}

/// What brings both sides together next, or what runs right now.
struct NextStep: View {
    let repository: GitRepository
    /// Without them, only the numbers are left.
    var showsWords = true
    let action: () -> Void

    var body: some View {
        if let activity = repository.activity {
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                if showsWords { Text(repository.progress ?? activity.title) }
            }
            .padding(.horizontal, BarButton<Text>.padding)
            .accessibilityElement(children: .combine)
            if activity.canStop {
                IconButton(label: "Stop", symbol: "xmark") {
                    // The button takes the place of the one that was just pressed.
                    if !NSApp.isSecondClick { repository.stop() }
                }
            }
        } else if let label = SyncLabel(repository) {
            let text = showsWords ? label.title : label.short
            BarButton(help: label.help, action: action) {
                Image(systemName: label.symbol).font(.system(size: 11, weight: .medium))
                if !text.isEmpty { Text(text) }
            }
            .foregroundStyle(label.isQuiet ? Color.brandMuted : .brandText)
        }
    }
}

/// What git did, said once, and mostly a way to take it back.
struct NoticeText: View {
    let notice: GitNotice

    var body: some View {
        HStack(spacing: 6) {
            Text(notice.text)
            if let action = notice.action { TextButton(title: action.title, size: .small, action: action.act) }
        }
    }
}

/// Marks what needs the user.
struct Alarm: View {
    var size: CGFloat = 13

    var body: some View {
        Image(nsImage: SolarIcon.dangerTriangle.image)
            .resizable()
            .frame(width: size, height: size)
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
            .foregroundStyle(Color.brandCoral)
    }
}

/// How far the checks of a host are, in the shapes that the sidebar has for a session.
struct ChecksGlyph: View {
    let state: HostChecks.State

    var body: some View {
        switch state {
        case .running: ProgressView().controlSize(.mini)
        case .failed: Alarm()
        case .passed: icon(.checkCircle)
        case .waiting, .stopped: icon(.pauseCircle)
        }
    }

    private func icon(_ icon: SolarIcon) -> some View {
        Image(nsImage: icon.image).resizable().frame(width: 13, height: 13)
    }
}
