import SwiftUI

/// What one terminal is doing and what it uses.
struct TerminalCard: View {
    private static let visiblePrograms = 5

    let pane: Pane
    @State private var monitor: UsageMonitor

    init(pane: Pane) {
        self.pane = pane
        _monitor = State(initialValue: UsageMonitor { [pane] })
    }

    var body: some View {
        let usage = monitor.usage[pane.id]
        CardLayout {
            CardHeader(title: pane.displayTitle, place: place)
            if !pane.isPaused, let status = pane.statusText() {
                Text(status)
                    .font(.system(size: 11, weight: pane.isStuck ? .medium : .regular))
                    .foregroundStyle(pane.isStuck ? Color.brandCoral : .brandMuted)
                if let detail = pane.agent?.detail, detail != status {
                    Text(detail)
                        .font(.system(size: 12))
                        .lineLimit(4)
                        .padding(.top, 6)
                }
            }
        } details: {
            if pane.session.device == nil {
                CardNote(
                    text: pane.isPaused
                        ? "Paused. \(pane.agentKind.name) continues when you open it." : "Starts when you open it."
                )
            } else {
                Figures(cpu: usage?.cpu, memory: usage?.memory, started: usage?.started)
                if let usage, usage.programs.count > 1 { programs(usage) }
                PortList(ports: usage?.ports ?? [])
            }
        }
        .task { await monitor.run() }
    }

    private var place: String {
        let folder = pane.title.isEmpty ? nil : pane.directory.abbreviatingHome
        return [folder, GitBranch.current(in: pane.directory)].compactMap { $0 }.joined(separator: ", ")
    }

    private func programs(_ usage: Usage) -> some View {
        let sorted = usage.programs.sorted { $0.memory > $1.memory }
        return UsageTable(
            rows: sorted.prefix(Self.visiblePrograms).map {
                .init(id: "\($0.id)", name: $0.name, cpu: $0.cpu, memory: $0.memory)
            },
            more: max(0, sorted.count - Self.visiblePrograms), noun: "program"
        )
    }
}

/// What all terminals of a workspace use together.
struct WorkspaceCard: View {
    private static let visibleTerminals = 8

    let workspace: Workspace
    @State private var monitor: UsageMonitor

    init(workspace: Workspace) {
        self.workspace = workspace
        _monitor = State(initialValue: UsageMonitor { workspace.panes })
    }

    var body: some View {
        let running = workspace.panes.compactMap { monitor.usage[$0.id] }
        let cpu = running.compactMap(\.cpu)
        CardLayout {
            CardHeader(title: workspace.name, place: workspace.folder.abbreviatingHome)
        } details: {
            if workspace.panes.isEmpty {
                CardNote(text: "No terminals.")
            } else {
                if workspace.panes.contains(where: { $0.session.device != nil }) {
                    Figures(
                        cpu: cpu.isEmpty ? nil : cpu.reduce(0, +),
                        memory: running.isEmpty ? nil : running.reduce(0) { $0 + $1.memory },
                        started: running.compactMap(\.started).min()
                    )
                }
                UsageTable(
                    rows: workspace.panes.prefix(Self.visibleTerminals).map { pane in
                        let usage = monitor.usage[pane.id]
                        return .init(
                            id: pane.id.uuidString, name: pane.displayTitle, cpu: usage?.cpu, memory: usage?.memory,
                            note: pane.session.device != nil ? nil : pane.isPaused ? "Paused" : "Not started"
                        )
                    },
                    more: max(0, workspace.panes.count - Self.visibleTerminals), noun: "terminal"
                )
                PortList(ports: running.flatMap(\.ports).sorted { $0.number < $1.number })
            }
        }
        .task { await monitor.run() }
    }
}

private struct CardLayout<Header: View, Details: View>: View {
    @ViewBuilder let header: Header
    @ViewBuilder let details: Details

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) { header }
                .padding(.horizontal, 8)
            details
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 14)
        .frame(width: 300, alignment: .leading)
        .foregroundStyle(Color.brandText)
    }
}

private struct CardHeader: View {
    let title: String
    let place: String

    var body: some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(3)
        if !place.isEmpty {
            Text(place)
                .font(.system(size: 11))
                .foregroundStyle(Color.brandMuted)
                .lineLimit(2)
                .truncationMode(.middle)
        }
    }
}

private struct CardNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Color.brandMuted)
            .padding(.horizontal, 8)
    }
}

private struct Figures: View {
    let cpu: Double?
    let memory: UInt64?
    let started: Date?

    var body: some View {
        HStack(spacing: 0) {
            figure("CPU", cpu?.percentLabel)
            figure("Memory", memory?.memoryLabel)
            figure("Open for", started?.ageLabel)
        }
        .padding(.horizontal, 8)
    }

    private func figure(_ name: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value ?? " ")
                .font(.system(size: 15, weight: .medium).monospacedDigit())
            Text(name)
                .font(.system(size: 11))
                .foregroundStyle(Color.brandMuted)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct UsageTable: View {
    struct Row: Identifiable {
        let id: String
        let name: String
        let cpu: Double?
        let memory: UInt64?
        /// Stands in for the numbers.
        var note: String?
    }

    let rows: [Row]
    let more: Int
    let noun: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(rows) { row in
                HStack(spacing: 0) {
                    Text(row.name)
                        .truncationMode(.tail)
                    Spacer(minLength: 8)
                    Group {
                        if let note = row.note {
                            Text(note).fixedSize()
                        } else {
                            Text(row.cpu?.percentLabel ?? "").frame(width: 48, alignment: .trailing)
                            Text(row.memory?.memoryLabel ?? "").frame(width: 64, alignment: .trailing)
                        }
                    }
                    .foregroundStyle(Color.brandMuted)
                }
                .accessibilityElement(children: .combine)
            }
            if more > 0 {
                Text("\(more) more \(noun)\(more == 1 ? "" : "s")")
                    .foregroundStyle(Color.brandMuted)
            }
        }
        .font(.system(size: 12).monospacedDigit())
        .lineLimit(1)
        .padding(.horizontal, 8)
    }
}

private struct PortList: View {
    let ports: [Usage.Port]

    var body: some View {
        if !ports.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(ports.enumerated()), id: \.offset) { _, port in
                    HoverRow(action: { open(port) }) {
                        Text(verbatim: "localhost:\(port.number)")
                        Spacer(minLength: 8)
                        Text(port.program).foregroundStyle(Color.brandMuted)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color.brandMuted)
                    }
                    .accessibilityLabel("Open localhost:\(String(port.number)) in the browser")
                }
            }
            .font(.system(size: 12).monospacedDigit())
            .lineLimit(1)
            .padding(.vertical, -4)
        }
    }

    private func open(_ port: Usage.Port) {
        if let url = URL(string: "http://localhost:\(port.number)") { NSWorkspace.shared.open(url) }
    }
}

extension Double {
    var percentLabel: String { self > 0 && self < 1 ? "<1%" : "\(Int(rounded()))%" }
}

extension UInt64 {
    var memoryLabel: String {
        let megabytes = Double(self) / 1_048_576
        return megabytes < 1000
            ? "\(Swift.max(1, Int(megabytes.rounded()))) MB"
            : "\((megabytes / 1024).formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en_US")))) GB"
    }
}

extension Date {
    var ageLabel: String {
        let minutes = Int(-timeIntervalSinceNow / 60)
        return switch minutes {
        case ..<1: "<1 min"
        case ..<60: "\(minutes) min"
        case ..<(60 * 24): "\(minutes / 60) h"
        default: "\(minutes / 60 / 24) d"
        }
    }
}
