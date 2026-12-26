import SwiftUI

/// A field for text with several lines on a panel. It grows with the text up to a height, and scrolls from there on.
struct MessageField: View {
    let prompt: String
    @Binding var text: String
    var minimumHeight: CGFloat = 0
    var maximumHeight: CGFloat = 132
    var takesKeyboard = false
    @FocusState private var isFocused: Bool

    /// The distance that the editor of macOS keeps on both sides of the text.
    private static let inset: CGFloat = 5

    var body: some View {
        // The editor takes all the height it can get. The same text behind it says how much it needs.
        Text(text.isEmpty || text.hasSuffix("\n") ? text + " " : text)
            .lineLimit(nil)
            .padding(.horizontal, Self.inset)
            .frame(maxWidth: .infinity, minHeight: minimumHeight, maxHeight: maximumHeight, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .hidden()
            .overlay {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $text)
                        .scrollContentBackground(.hidden)
                        .scrollIndicators(.never)
                        .focused($isFocused)
                        .accessibilityLabel(prompt)
                        // Tab goes on as in other fields, and is no part of a message.
                        .onKeyPress(keys: [.tab]) { press in
                            if press.modifiers.contains(.shift) {
                                NSApp.keyWindow?.selectPreviousKeyView(nil)
                            } else {
                                NSApp.keyWindow?.selectNextKeyView(nil)
                            }
                            return .handled
                        }
                    if text.isEmpty {
                        Text(prompt)
                            .foregroundStyle(Color.brandMuted)
                            .padding(.horizontal, Self.inset)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            }
            .font(.system(size: 12))
            // The text begins where it does in the other fields.
            .padding(.horizontal, -Self.inset)
            .panelField()
            .onAppear { if takesKeyboard { isFocused = true } }
    }
}
