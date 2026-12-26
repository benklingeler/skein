import AppKit
import GhosttyTerminal

/// Keeps a closed terminal until its shell is gone and its last output is read.
///
/// Ghostty frees a terminal on the main thread, where it waits for the shell and for the thread that reads the output.
/// That thread waits for the main thread as soon as it has more titles or bells for it than fit in the queue between
/// them. Freed right away, a terminal with a busy program would stop the whole app for good.
final class ClosedTerminal {
    /// After this many rounds without news, 300 ms in all, everything is read. Ghostty passes on only one bell in
    /// 100 ms, however many it reads.
    private static let quietRounds = 30

    private let view: TerminalView
    private let surface: TerminalSurface
    private let shell: ProcessTable.Entry?
    private let engine: TerminalEngine
    private var roundsWithoutNews = 0

    static func end(_ view: TerminalView, surface: TerminalSurface, device: dev_t, engine: TerminalEngine) {
        let closed = ClosedTerminal(view, surface: surface, device: device, engine: engine)
        Task { await closed.waitForTheEnd() }
    }

    private init(_ view: TerminalView, surface: TerminalSurface, device: dev_t, engine: TerminalEngine) {
        self.view = view
        self.surface = surface
        self.engine = engine
        shell = ProcessTable.current().shells(startedBy: getpid()).first { $0.terminal == device }
        view.setSurfaceVisible(false)
        view.delegate = self
    }

    private func waitForTheEnd() async {
        while roundsWithoutNews < Self.quietRounds {
            roundsWithoutNews = hangUp() ? 0 : roundsWithoutNews + 1
            engine.controller.tick()
            try? await Task.sleep(for: .milliseconds(10))
        }
        engine.endSearch(in: surface)
        // Without a controller the view frees its terminal.
        view.controller = nil
    }

    /// Tells the shell that its terminal is gone, as closing does, and returns whether it still runs.
    private func hangUp() -> Bool {
        guard let shell else { return false }
        return killpg(shell.group, SIGHUP) == 0 || errno != ESRCH
    }
}

extension ClosedTerminal: TerminalSurfaceTitleDelegate, TerminalSurfacePwdDelegate, TerminalSurfaceBellDelegate,
    TerminalSurfaceCommandFinishedDelegate, TerminalSurfaceProgressReportDelegate, TerminalSurfaceColorChangeDelegate,
    TerminalSurfaceMouseShapeDelegate, TerminalSurfaceDesktopNotificationDelegate
{
    func terminalDidChangeTitle(_: String) { roundsWithoutNews = 0 }
    func terminalDidChangeWorkingDirectory(_: String) { roundsWithoutNews = 0 }
    func terminalDidRingBell() { roundsWithoutNews = 0 }
    func terminalDidFinishCommand(exitCode _: Int?, durationNanos _: UInt64) { roundsWithoutNews = 0 }
    func terminalDidReportProgress(state _: TerminalProgressState, percent _: Int?) { roundsWithoutNews = 0 }
    func terminalDidChangeColor(_: TerminalColorChange) { roundsWithoutNews = 0 }
    func terminalDidChangeMouseShape(_: TerminalMouseShape) { roundsWithoutNews = 0 }
    func terminalDidRequestDesktopNotification(title _: String, body _: String) { roundsWithoutNews = 0 }
}
