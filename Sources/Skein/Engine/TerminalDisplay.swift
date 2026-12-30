import AppKit
import GhosttyTerminal
import Observation

/// What a terminal shows around its text: how far it is scrolled, how far a program is, and the link under the pointer.
@Observable
final class TerminalDisplay {
    /// Counted in rows.
    struct Scroll: Equatable {
        var total = 0
        var offset = 0
        var visible = 0

        /// The rows below the visible ones.
        var below: Int { max(0, total - offset - visible) }
        var isPossible: Bool { total > visible && visible > 0 }
    }

    struct Progress: Equatable {
        enum State { case running, paused, failed }

        let state: State
        /// From 0 to 1, nil if the program does not know.
        let fraction: Double?
    }

    private(set) var scroll = Scroll()
    private(set) var progress: Progress?
    private(set) var link: String?

    /// A program that was killed cannot take its progress back.
    static let progressLifetime: Duration = .seconds(15)
    @ObservationIgnored private var progressEnd: Task<Void, Never>?

    func scrolled(to scroll: Scroll) {
        if scroll != self.scroll { self.scroll = scroll }
    }

    func hovered(over link: String?) {
        let link = link.flatMap { $0.isEmpty ? nil : $0 }
        if link != self.link { self.link = link }
    }

    func progressed(to progress: Progress?, lifetime: Duration = progressLifetime) {
        progressEnd?.cancel()
        progressEnd = nil
        if progress != self.progress { self.progress = progress }
        guard progress != nil else { return }
        progressEnd = Task { [weak self] in
            try? await Task.sleep(for: lifetime)
            if !Task.isCancelled { self?.progress = nil }
        }
    }
}

extension TerminalSession: TerminalSurfaceScrollbarDelegate, TerminalSurfaceHoverLinkDelegate {
    func terminalDidUpdateScrollbar(_ scrollbar: TerminalScrollbar) {
        display.scrolled(to: .init(
            total: Int(clamping: scrollbar.total), offset: Int(clamping: scrollbar.offset),
            visible: Int(clamping: scrollbar.len)
        ))
    }

    func terminalDidUpdateHoverLink(_ url: String?) {
        display.hovered(over: url)
    }
}

extension TerminalSession: TerminalSurfaceProgressReportDelegate {
    func terminalDidReportProgress(state: TerminalProgressState, percent: Int?) {
        let fraction = percent.map { Double(min(max($0, 0), 100)) / 100 }
        switch state {
        case .remove: display.progressed(to: nil)
        case .set: display.progressed(to: .init(state: .running, fraction: fraction ?? 0))
        case .indeterminate: display.progressed(to: .init(state: .running, fraction: nil))
        case .pause: display.progressed(to: .init(state: .paused, fraction: fraction ?? display.progress?.fraction))
        case .error: display.progressed(to: .init(state: .failed, fraction: fraction ?? display.progress?.fraction))
        }
    }
}
