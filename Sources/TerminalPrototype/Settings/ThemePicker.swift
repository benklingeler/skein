import SwiftUI

/// The theme for light or dark, with all others to choose from. A choice shows in the terminals at once.
struct ThemePicker: View {
    let title: String
    let standard: TerminalColors
    @Binding var name: String?
    @State private var isOpen = false

    var body: some View {
        LabeledContent(title) {
            Button { isOpen = true } label: {
                HStack(spacing: 8) {
                    ThemeSwatch(colors: current)
                    Text(current.name)
                    // Looks like the menus next to it.
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 16, height: 16)
                        .background(.quaternary, in: .rect(cornerRadius: 5))
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                ThemeList(themes: themes, selection: Binding(
                    get: { current.name }, set: { name = $0 == standard.name ? nil : $0 }
                ))
            }
            .accessibilityLabel("\(title): \(current.name)")
        }
    }

    private var themes: [TerminalColors] { [standard] + TerminalColors.all.filter { $0.isDark == standard.isDark } }
    private var current: TerminalColors { themes.first { $0.name == name } ?? standard }
}

struct ThemeList: View {
    let themes: [TerminalColors]
    @Binding var selection: String
    @State private var search = ""
    @FocusState private var isSearching: Bool

    var body: some View {
        VStack(spacing: 0) {
            TextField("Search \(themes.count) themes", text: $search)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                .focused($isSearching)
                .onSubmit { move(by: 0) }
                .onKeyPress(.downArrow) { move(by: 1); return .handled }
                .onKeyPress(.upArrow) { move(by: -1); return .handled }
                .padding(10)
            Divider()
            if found.isEmpty {
                Text("No theme has this name.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { scroll in
                    List(found, selection: Binding(get: { selection }, set: { if let name = $0 { selection = name } })) {
                        theme in
                        HStack(spacing: 10) {
                            ThemeSwatch(colors: theme)
                            Text(theme.name).lineLimit(1)
                        }
                        .padding(.vertical, 2)
                    }
                    .onAppear { scroll.scrollTo(selection, anchor: .center) }
                    .onChange(of: selection) { scroll.scrollTo(selection) }
                }
            }
        }
        .frame(width: 300, height: 380)
        .onAppear { isSearching = true }
    }

    private var found: [TerminalColors] { TerminalColors.search(search, in: themes) }

    private func move(by step: Int) {
        if let name = TerminalColors.neighbor(of: selection, by: step, in: found) { selection = name }
    }
}

extension TerminalColors {
    static func search(_ text: String, in themes: [TerminalColors]) -> [TerminalColors] {
        let words = text.split(separator: " ")
        return themes.filter { theme in words.allSatisfy { theme.name.localizedStandardContains($0) } }
    }

    /// The first theme if the chosen one is not among them. Stops at both ends.
    static func neighbor(of name: String, by step: Int, in themes: [TerminalColors]) -> String? {
        guard let index = themes.firstIndex(where: { $0.name == name }) else { return themes.first?.name }
        return themes[min(max(index + step, 0), themes.count - 1)].name
    }
}

/// How a theme looks: a letter on its background, and the colors that programs use most.
struct ThemeSwatch: View {
    let colors: TerminalColors

    var body: some View {
        HStack(spacing: 3) {
            Text("a").font(.system(size: 11, design: .monospaced)).foregroundStyle(color(colors.foreground))
            ForEach(1 ..< 7) { index in
                Circle().fill(color(colors.palette[index])).frame(width: 6, height: 6)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 18)
        .background(color(colors.background), in: .rect(cornerRadius: 4))
        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.brandLine) }
        .accessibilityHidden(true)
    }

    private func color(_ hex: String) -> Color { Color(nsColor: NSColor(hex: hex)) }
}
