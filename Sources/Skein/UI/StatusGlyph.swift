import SwiftUI

/// The state of a terminal in one icon. A finished terminal keeps its shape once seen and only turns muted.
struct StatusGlyph: View {
    let pane: Pane
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let icon = icon
        ZStack {
            if let icon {
                Image(nsImage: icon.image)
                    .foregroundStyle(color)
                    .modifier(Wave(isOn: icon == .hand && !reduceMotion))
                    .id(icon)
                    .transition(change)
            } else {
                ProgressView().controlSize(.mini).transition(change)
            }
        }
        .frame(width: 16, height: 16)
        .fades(with: color)
        .moves(with: icon)
    }

    private var change: AnyTransition {
        reduceMotion ? .identity : .scale(scale: 0.4).combined(with: .opacity)
    }

    /// Nil for the spinner.
    private var icon: SolarIcon? {
        switch pane.status?.phase {
        case .working: nil
        case .idle: .record
        case .waiting: .hand
        case .failed: .dangerTriangle
        case .finished: .checkCircle
        case nil: pane.isPaused ? .pauseCircle : .altArrowRight
        }
    }

    private var color: Color {
        if pane.isStuck { return .brandCoral }
        return pane.agent?.phase == .finished && pane.agent?.isSeen == false ? .brandText : .brandMuted
    }
}

/// The hand waves once when it appears.
private struct Wave: ViewModifier {
    let isOn: Bool
    @State private var hasAppeared = false

    func body(content: Content) -> some View {
        content
            .keyframeAnimator(initialValue: 0.0, trigger: hasAppeared) { view, angle in
                view.rotationEffect(.degrees(isOn ? angle : 0), anchor: .bottom)
            } keyframes: { _ in
                CubicKeyframe(-16, duration: 0.14)
                CubicKeyframe(14, duration: 0.16)
                CubicKeyframe(-9, duration: 0.14)
                CubicKeyframe(0, duration: 0.16)
            }
            .onAppear { hasAppeared = true }
    }
}

extension AgentStatus {
    func label(namesTools: Bool) -> String {
        switch phase {
        case .idle: "Ready"
        case .working: "Working"
        case let .waiting(.permission(tool)): namesTools ? "Allow \(Self.toolLabel(tool))?" : Self.request(for: tool)
        case .waiting(.question): "Has a question"
        case .waiting(.plan): "Plan to review"
        case .waiting(.input): "Needs your input"
        case .waiting(.password): "Asks for a password"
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

    func label(at date: Date, namesTools: Bool) -> String {
        let label = label(namesTools: namesTools)
        let minutes = Int(date.timeIntervalSince(since) / 60)
        guard minutes > 0, phase != .idle else { return label }
        return "\(label), \(minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h")"
    }

    /// What a tool would do, for people who do not know its name.
    private static func request(for tool: String) -> String {
        switch tool {
        case "Bash", "Shell": "Wants to run a command"
        case "Edit", "MultiEdit", "NotebookEdit", "Write": "Wants to change a file"
        case "Read": "Wants to read a file"
        case "WebFetch", "Web Fetch", "WebSearch": "Wants to look something up online"
        default: "Needs your permission"
        }
    }

    /// "mcp__calendar__list_events" becomes "list_events".
    private static func toolLabel(_ tool: String) -> String {
        tool.hasPrefix("mcp__") ? tool.components(separatedBy: "__").last ?? tool : tool
    }
}
