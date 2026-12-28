import SwiftUI

/// The lines of one file that changed. Each has a sign besides its color.
struct DiffLines: View {
    let diff: GitDiff

    var body: some View {
        if diff.isBinary {
            note("This file is not text.")
        } else if diff.lines.isEmpty {
            note("The text is the same.")
        } else {
            ForEach(diff.lines) { DiffLine(line: $0, numberWidth: numberWidth) }
            if diff.hidden > 0 { note("\(diff.hidden.formatted(.number.locale(.interface))) more lines are left out.") }
        }
    }

    /// Room for the longest number of a line.
    private var numberWidth: CGFloat {
        let last = diff.lines.reduce(0) { max($0, $1.oldNumber ?? 0, $1.newNumber ?? 0) }
        return CGFloat(max(2, "\(last)".count)) * 6.6 + 8
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Color.brandMuted)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DiffLine: View {
    let line: GitDiff.Line
    let numberWidth: CGFloat

    var body: some View {
        switch line.kind {
        case .part:
            Text(line.text.isEmpty ? " " : line.text)
                .lineLimit(1)
                .foregroundStyle(Color.brandMuted)
                .padding(.leading, 2 * numberWidth + 18)
                .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                .background(Color.brandText.opacity(0.04))
                .font(Self.font)
        case .note:
            Text(line.text)
                .foregroundStyle(Color.brandMuted)
                .padding(.leading, 2 * numberWidth + 18)
                .padding(.vertical, 2)
                .font(.system(size: 11))
        case .same, .added, .removed:
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                number(line.oldNumber)
                number(line.newNumber)
                Text(sign).foregroundStyle(color).frame(width: 18)
                Text(line.text.isEmpty ? " " : line.text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(Self.font)
            .padding(.trailing, 10)
            .padding(.vertical, 1.5)
            .background(line.kind == .same ? .clear : color.opacity(0.12))
            .accessibilityElement(children: .combine)
        }
    }

    private static let font = Font.system(size: 11, design: .monospaced)

    private func number(_ number: Int?) -> some View {
        Text(number.map(String.init) ?? "")
            .foregroundStyle(Color.brandMuted)
            .frame(width: numberWidth, alignment: .trailing)
            .accessibilityHidden(true)
    }

    private var sign: String {
        switch line.kind {
        case .added: "+"
        case .removed: "−"
        default: " "
        }
    }

    private var color: Color { line.kind == .added ? .brandAdded : .brandRemoved }
}

/// How many lines of a file came and went.
struct DiffCount: View {
    let diff: GitDiff

    var body: some View {
        HStack(spacing: 5) {
            if diff.added > 0 { Text("+\(diff.added)").foregroundStyle(Color.brandAdded) }
            if diff.removed > 0 { Text("−\(diff.removed)").foregroundStyle(Color.brandRemoved) }
        }
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(diff.added) added, \(diff.removed) removed")
    }
}

/// The name of a file with its folder, which gives way first.
struct FileName: View {
    let change: GitChange

    var body: some View {
        Text(change.isFolder ? change.name + "/" : change.name).layoutPriority(1)
        if !change.folder.isEmpty {
            Text(change.folder).foregroundStyle(Color.brandMuted).truncationMode(.head)
        }
    }
}

extension GitChange {
    /// The word for what happened to the file. Nil for one whose text only changed, as most do.
    var word: String? {
        switch kind {
        case .added, .untracked: "new"
        case .deleted: "deleted"
        case .renamed: "renamed"
        case .copied: "copied"
        case .typeChanged: "other type"
        case .conflict: isDeletedOnOneSide ? "deleted on one side" : "conflict"
        case .modified: isSubmodule ? "at another commit" : nil
        }
    }

    /// Whether it is a file that is there, and not a folder or a repository in this one.
    var canOpen: Bool { kind != .deleted && !isFolder && !isSubmodule }

    /// Everything about it in one line.
    var summary: String {
        [oldPath.map { "\(path), was \($0)" } ?? path, word].compactMap(\.self).joined(separator: ", ")
    }
}
