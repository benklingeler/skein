import SwiftUI

/// The state of a terminal in one symbol. Each state has its own shape, so none depends on color alone.
struct StatusGlyph: View {
    let pane: Pane

    var body: some View {
        content.frame(width: 16, height: 16)
    }

    @ViewBuilder private var content: some View {
        switch pane.agent?.phase {
        case .working:
            FlyingMark().frame(width: 13, height: 13)
        case .idle:
            MarkShape().fill(Color.brandMuted).frame(width: 13, height: 13)
        case .waiting:
            symbol("hand.raised.fill", .brandCoral)
        case .failed:
            symbol("exclamationmark.triangle.fill", .brandCoral)
        case .finished:
            pane.agent?.isSeen == true
                ? symbol("checkmark.circle", .brandMuted)
                : symbol("checkmark.circle.fill", .brandText)
        case nil:
            pane.isPaused
                ? symbol("pause.circle", .brandMuted)
                : symbol("chevron.right", .brandMuted, size: 10)
        }
    }

    private func symbol(_ name: String, _ color: Color, size: CGFloat = 13) -> some View {
        Image(systemName: name)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(color)
    }
}

extension AgentStatus {
    var label: String {
        switch phase {
        case .idle: "Ready"
        case .working: "Working"
        case let .waiting(.permission(tool)): "Allow \(Self.toolLabel(tool))?"
        case .waiting(.question): "Has a question"
        case .waiting(.plan): "Plan to review"
        case .waiting(.input): "Needs your input"
        case .finished: "Finished"
        case let .failed(reason): reason
        }
    }

    /// Waiting for the user or stopped by an error.
    var isStuck: Bool {
        switch phase {
        case .waiting, .failed: true
        case .idle, .working, .finished: false
        }
    }

    func label(at date: Date) -> String {
        let minutes = Int(date.timeIntervalSince(since) / 60)
        guard minutes > 0, phase != .idle else { return label }
        return "\(label), \(minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h")"
    }

    /// "mcp__calendar__list_events" becomes "list_events".
    private static func toolLabel(_ tool: String) -> String {
        tool.hasPrefix("mcp__") ? tool.components(separatedBy: "__").last ?? tool : tool
    }
}
