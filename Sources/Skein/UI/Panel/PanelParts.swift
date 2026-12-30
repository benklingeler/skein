import SwiftUI

/// A row in a list of the git panel. What else it can do shows at its end under the pointer.
struct PanelRow<Leading: View, Content: View, Actions: View>: View {
    /// What the row is, for people who do not see it.
    let label: String
    var isSelected = false
    var height: CGFloat = 28
    /// Whether the end of the row also shows without the pointer.
    var keepsActions = false
    /// The first click can have changed the list, so the second one would hit another row.
    var onSecondClick: () -> Void = {}
    let action: () -> Void
    @ViewBuilder let leading: Leading
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            leading
            HStack(spacing: 6) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                // Clicks go to the button behind it.
                .allowsHitTesting(false)
            if isHovered || keepsActions { HStack(spacing: 0) { actions } }
        }
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(height: height)
        .background {
            Button { NSApp.isSecondClick ? onSecondClick() : action() } label: {
                RoundedRectangle(cornerRadius: 6).fill(background).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
        .fades(with: background)
        .onHover { isHovered = $0 }
    }

    private var background: Color {
        isSelected ? .brandHighlight : isHovered ? .brandText.opacity(0.06) : .clear
    }
}

extension NSApplication {
    /// Whether the user double-clicks right now. AppKit raises an exception if a key is asked for its clicks.
    var isSecondClick: Bool {
        guard let event = currentEvent, [.leftMouseDown, .leftMouseUp].contains(event.type) else { return false }
        return event.clickCount > 1
    }
}

/// A word for a page or a part of a list, on a ground of its own when that is open.
struct PanelTab: View {
    let title: String
    var count = 0
    let isSelected: Bool
    let select: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 5) {
                Text(title).foregroundStyle(isSelected ? Color.brandText : .brandMuted)
                if count > 0 { Text(count.formatted(.number.locale(.interface))).foregroundStyle(Color.brandMuted) }
            }
            .font(.system(size: 13, weight: .medium).monospacedDigit())
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(background, in: .rect(cornerRadius: 6))
            .contentShape(.rect)
            .fades(with: background)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var background: Color {
        isSelected ? .brandHighlight : isHovered ? .brandText.opacity(0.06) : .clear
    }
}

/// A checkbox in the colors of the brand. It can also stand for a part.
struct CheckButton: View {
    enum Mark {
        case on, off, mixed

        var symbol: String {
            switch self {
            case .on: "checkmark.square.fill"
            case .off: "square"
            case .mixed: "minus.square.fill"
            }
        }
    }

    let label: String
    let mark: Mark
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: mark.symbol)
                .font(.system(size: 14))
                .foregroundStyle(mark == .off ? Color.brandMuted : .brandText)
                .frame(width: 22, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityValue(mark == .on ? "Checked" : mark == .off ? "Not checked" : "Partly checked")
    }
}

/// Stands over a part of a list.
struct PanelTitle<Actions: View>: View {
    let text: String
    /// By default the text begins where the icons of the rows do.
    var inset: CGFloat = 10
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 2) {
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.brandMuted)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            actions
        }
        .lineLimit(1)
        .padding(.leading, inset)
        .padding(.trailing, 2)
        .frame(height: 28)
    }
}

extension PanelTitle where Actions == EmptyView {
    init(_ text: String, inset: CGFloat = 10) {
        self.init(text: text, inset: inset) {}
    }
}

/// Said in the middle of a page that has nothing to show.
struct PanelNote<Actions: View>: View {
    let title: String
    var text = ""
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 6) {
            Text(title).font(.system(size: 13, weight: .medium))
            if !text.isEmpty {
                Text(text)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.brandMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) { actions }.padding(.top, 8)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 280)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension PanelNote where Actions == EmptyView {
    init(title: String, text: String = "") {
        self.init(title: title, text: text) {}
    }
}

/// Divides the parts of a panel.
struct PanelLine: View {
    var body: some View { Rectangle().fill(Color.brandHighlight).frame(height: 1) }
}

/// Stands before the text of a field that searches.
struct SearchMark: View {
    var body: some View {
        Image(systemName: "magnifyingglass")
            .font(.system(size: 12))
            .foregroundStyle(Color.brandMuted)
            .accessibilityHidden(true)
    }
}

/// A field on the panel. SwiftUI's own have another shape and a ring in the color of the Mac.
struct PanelField: ViewModifier {
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.brandText.opacity(0.05), in: .rect(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.brandText.opacity(0.14)) }
    }
}

extension View {
    func panelField() -> some View { modifier(PanelField()) }

    /// The look of everything that lies above the window.
    func panelSurface() -> some View {
        foregroundStyle(Color.brandText)
            // Not "in:" the shape, which plain backgrounds inside would take over.
            .background(Color.brandSelection)
            .clipShape(.rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.brandLine) }
    }
}
