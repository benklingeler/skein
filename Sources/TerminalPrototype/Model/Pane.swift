import Foundation
import Observation

/// One terminal in a workspace and the Claude Code session that may run in it.
@Observable
final class Pane: Identifiable {
    let id: UUID
    @ObservationIgnored let session: TerminalSession
    private(set) var title = ""
    private(set) var directory: String
    private(set) var agent: AgentStatus?
    /// The Claude session to continue after a restart. A session without a prompt cannot be continued.
    private(set) var claudeSession: UUID?
    private var hasStarted = false

    struct Saved: Codable {
        let id: UUID
        let directory: String
        let title: String
        let claudeSession: UUID?
    }

    init(id: UUID, directory: String, session: TerminalSession) {
        self.id = id
        self.directory = directory
        self.session = session
    }

    init(_ saved: Saved, session: TerminalSession) {
        id = saved.id
        directory = saved.directory
        title = saved.title
        claudeSession = saved.claudeSession
        self.session = session
    }

    var saved: Saved {
        Saved(id: id, directory: directory, title: claudeSession == nil ? "" : title, claudeSession: claudeSession)
    }

    /// A Claude session from before the restart that continues once its tab is opened.
    var isPaused: Bool { claudeSession != nil && !hasStarted }

    func started() {
        hasStarted = true
    }

    func directoryChanged(to path: String) {
        directory = path
    }

    func titleChanged(to raw: String, now: Date = .now) {
        let parsed = TerminalTitle(raw)
        // Many zsh setups show "user@host:folder" at the prompt; the sidebar shows the folder itself.
        guard !parsed.text.hasPrefix("\(NSUserName())@") else { return title = "" }
        // Claude redraws its title several times a second while it works.
        if parsed.text != title { title = parsed.text }
        if parsed.showsSpinner, let agent {
            let next = agent.afterTitleSpinnerStarted(now: now)
            if next != agent { self.agent = next }
        }
    }

    func received(_ event: HookEvent, isWatched: Bool, now: Date = .now) {
        let next = AgentStatus.next(after: agent, event: event, now: now)
        if next != agent { agent = next }
        if isWatched { markSeen() }
        let session = Self.resumableSession(after: event)
        if session != claudeSession { claudeSession = session }
    }

    private static func resumableSession(after event: HookEvent) -> UUID? {
        switch HookEvent.Name(rawValue: event.name) {
        case .sessionEnd: nil
        case .sessionStart where ["startup", "clear"].contains(event.source): nil
        default: UUID(uuidString: event.sessionID)
        }
    }

    func markSeen() {
        guard agent?.isSeen == false else { return }
        agent?.isSeen = true
    }

    /// Claude Code reports no end when it is killed; the shell prompt coming back shows it.
    func commandFinished() {
        guard agent != nil else { return }
        agent = nil
        claudeSession = nil
    }
}

/// A terminal title without the status symbol Claude Code puts in front of it.
struct TerminalTitle: Equatable {
    let text: String
    let showsSpinner: Bool

    init(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let symbol = trimmed.unicodeScalars.first,
              Self.isSpinner(symbol) || Self.idleSymbols.contains(symbol)
        else {
            text = trimmed
            showsSpinner = false
            return
        }
        text = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
        showsSpinner = Self.isSpinner(symbol)
    }

    private static let idleSymbols: Set<Unicode.Scalar> = ["✳"]

    /// Claude Code 2.1.358 alternates ◐ and ◑; other versions use braille dots.
    private static func isSpinner(_ symbol: Unicode.Scalar) -> Bool {
        ("◐" ... "◓").contains(symbol) || ("\u{2801}" ... "\u{28FF}").contains(symbol)
    }
}
