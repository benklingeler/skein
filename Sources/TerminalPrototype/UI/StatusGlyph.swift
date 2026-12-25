import SwiftUI

/// The state of a terminal in one icon. A finished terminal keeps its shape once seen and only turns muted.
struct StatusGlyph: View {
    let pane: Pane

    var body: some View {
        content.frame(width: 16, height: 16)
    }

    @ViewBuilder private var content: some View {
        switch pane.agent?.phase {
        case .working:
            ProgressView().controlSize(.mini)
        case .idle:
            icon(.record, .brandMuted)
        case .waiting:
            icon(.hand, .brandCoral)
        case .failed:
            icon(.dangerTriangle, .brandCoral)
        case .finished:
            icon(.checkCircle, pane.agent?.isSeen == true ? .brandMuted : .brandText)
        case nil:
            icon(pane.isPaused ? .pauseCircle : .altArrowRight, .brandMuted)
        }
    }

    private func icon(_ icon: SolarIcon, _ color: Color) -> some View {
        Image(nsImage: icon.image).foregroundStyle(color)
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
