import AppKit
import SwiftUI

/// A form that hangs on a window until it is answered.
enum Sheet {
    /// The content gets what closes it.
    static func open(over window: NSWindow, _ content: (@escaping () -> Void) -> some View) {
        // A window can only show one. A second would wait behind it without a sign.
        guard window.attachedSheet == nil else { return NSSound.beep() }
        let sheet = NSWindow()
        let view = content { [weak window, weak sheet] in
            if let sheet { window?.endSheet(sheet) }
        }
        // As high as the content needs, also after it changed.
        sheet.contentViewController = NSHostingController(rootView: view.fixedSize(horizontal: false, vertical: true))
        // Without this, Quit would do nothing until there is an answer.
        sheet.preventsApplicationTerminationWhenModal = false
        window.beginSheet(sheet)
    }
}

/// A row of a form in a sheet: what it is, the control, and a line that explains it.
struct FormRow<Control: View, Note: View>: View {
    let title: String
    @ViewBuilder let control: Control
    @ViewBuilder let note: Note

    var body: some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(title).gridColumnAlignment(.trailing)
            VStack(alignment: .leading, spacing: 4) {
                control
                note
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension FormRow where Note == EmptyView {
    init(title: String, @ViewBuilder control: () -> Control) {
        self.init(title: title, control: control) {}
    }
}

/// Something in a form that does not work, and what to do about it.
struct FormProblem: View {
    let title: String
    var advice: String?
    /// Not needed where the sign stands beside it already.
    var showsSign = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if showsSign { Alarm() }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Color.brandCoral)
                if let advice { Text(advice).foregroundStyle(.secondary) }
            }
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

/// The path of a folder, with the button that chooses another one.
struct FolderRow: View {
    let folder: String
    let message: String
    let choose: (String) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(folder.abbreviatingHome).lineLimit(1).truncationMode(.middle).help(folder)
            Button("Choose…", action: open).accessibilityLabel("Choose another folder")
        }
    }

    private func open() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = message
        panel.prompt = "Choose"
        panel.directoryURL = URL(filePath: folder, directoryHint: .isDirectory)
        if panel.runModal() == .OK, let url = panel.url { choose(url.path(percentEncoded: false).withoutLastSlash) }
    }
}

private extension String {
    var withoutLastSlash: String { count > 1 && hasSuffix("/") ? String(dropLast()) : self }
}
