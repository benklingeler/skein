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
    private(set) var tasks = TaskList()
    /// What a program says it is doing, with "sk status".
    private(set) var note: String?
    /// The session that the status is about.
    @ObservationIgnored private var agentSession: String?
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
        guard !isFromNestedSession(event) else { return }
        let next = AgentStatus.next(after: agent, event: event, now: now)
        if next != agent { agent = next }
        agentSession = next == nil ? nil : event.sessionID
        if isWatched { markSeen() }
        var tasks = tasks
        tasks.received(event)
        if tasks != self.tasks { self.tasks = tasks }
        if Self.endsNote(event) { noteChanged(to: "") }
        let session = Self.resumableSession(after: event)
        if session != claudeSession { claudeSession = session }
    }

    /// Claude can start another `claude`, for example in a script. It has the same pane but is not what the user sees.
    private func isFromNestedSession(_ event: HookEvent) -> Bool {
        guard agent != nil, let agentSession, agentSession != event.sessionID else { return false }
        return event.name != HookEvent.Name.sessionStart.rawValue || event.source == "startup"
    }

    /// What Claude said about its work holds for one turn.
    private static func endsNote(_ event: HookEvent) -> Bool {
        switch HookEvent.Name(rawValue: event.name) {
        case .userPromptSubmit, .stop, .stopFailure, .interrupt, .sessionEnd: true
        default: false
        }
    }

    func noteChanged(to text: String) {
        let note = text.isEmpty ? nil : text
        if note != self.note { self.note = note }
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
        noteChanged(to: "")
        guard agent != nil else { return }
        agent = nil
        agentSession = nil
        tasks = TaskList()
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
