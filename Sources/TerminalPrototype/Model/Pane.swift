import Foundation
import Observation
import SkeinLink

/// One terminal in a workspace and the agent session that may run in it.
@Observable
final class Pane: Identifiable {
    let id: UUID
    @ObservationIgnored let session: TerminalSession
    @ObservationIgnored let shell: PaneShell
    @ObservationIgnored let settings: AppSettings
    /// Set by the programs in the terminal.
    private(set) var title = ""
    /// Chosen by the user, over any title.
    private(set) var name: String?
    /// Whether the sidebar shows a field for the name.
    var isRenaming = false
    private(set) var directory: String
    private(set) var agent: AgentStatus?
    /// A program that asks for a password while the user looks at something else.
    private var passwordRequest: AgentStatus?
    /// What the user has to know about the terminal.
    var status: AgentStatus? { passwordRequest ?? agent }
    private(set) var tasks = TaskList()
    /// What a program says it is doing, with "sk status".
    private(set) var note: String?
    /// Whose session the status is about.
    private(set) var agentKind = Agent.claude
    /// The session that the status is about.
    @ObservationIgnored private var statusSession: String?
    /// The session to continue after a restart. A session without a prompt cannot be continued.
    private(set) var resumable: AgentSession?
    private(set) var hasStarted = false
    /// Whether the shell starts before the user first looks at it, for a command that runs beside others.
    @ObservationIgnored var startsHidden = false
    /// The shell sets titles of its own before a restored session runs again.
    @ObservationIgnored private var keepsTitle = false
    @ObservationIgnored private var titleShowsSpinner = false

    struct Saved: Codable {
        let id: UUID
        let directory: String
        let title: String
        /// The session of any agent. The name is from the time when Claude was the only one.
        let claudeSession: UUID?
        /// Nil for Claude.
        var agent: Agent?
        var name: String?

        var session: AgentSession? { claudeSession.map { AgentSession(agent: agent ?? .claude, id: $0) } }
    }

    init(id: UUID, directory: String, session: TerminalSession, services: ShellServices = ShellServices()) {
        self.id = id
        self.directory = directory
        self.session = session
        settings = services.settings
        shell = PaneShell(services: services, session: session)
        session.readTitle = { [weak self] in self?.displayTitle }
    }

    init(_ saved: Saved, session: TerminalSession, services: ShellServices = ShellServices()) {
        settings = services.settings
        shell = PaneShell(services: services, session: session)
        id = saved.id
        directory = saved.directory
        title = saved.title
        name = saved.name
        resumable = saved.session
        agentKind = saved.session?.agent ?? .claude
        keepsTitle = saved.session != nil
        self.session = session
        session.readTitle = { [weak self] in self?.displayTitle }
    }

    var saved: Saved {
        Saved(
            id: id, directory: directory, title: resumable == nil ? "" : title, claudeSession: resumable?.id,
            agent: resumable.flatMap { $0.agent == .claude ? nil : $0.agent }, name: name
        )
    }

    /// Without a name, the terminal is called what its programs say again.
    func rename(to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = name.isEmpty ? nil : name
    }

    /// What the terminal shows, to show it again later. An agent brings its conversation back itself, and the
    /// picture of a program that fills the window says nothing without the program.
    var savableOutput: String? {
        guard resumable == nil, hasStarted, shell.isAtPrompt || session.display.scroll.isPossible else { return nil }
        return SavedOutput.text(of: session.text, line: shell.isAtPrompt ? shell.line : nil)
    }

    /// A session from before the restart that continues once its tab is opened.
    var isPaused: Bool { resumable != nil && !hasStarted }

    func started() {
        hasStarted = true
    }

    func directoryChanged(to path: String) {
        directory = path
    }

    func titleChanged(to raw: String, now: Date = .now) {
        let parsed = TerminalTitle(raw)
        follow(parsed, now: now)
        guard !parsed.isOnlyStatus, !keepsTitle || parsed.hasSymbol else { return }
        // Many zsh setups show "user@host:folder" at the prompt; the sidebar shows the folder itself.
        guard !parsed.text.hasPrefix("\(NSUserName())@") else { return title = "" }
        // Claude redraws its title several times a second while it works.
        if parsed.text != title { title = parsed.text }
    }

    private func follow(_ title: TerminalTitle, now: Date) {
        // The spinner of Codex goes on while its hooks run, so only one that starts again ends the waiting.
        let isRunningAgain = title.showsSpinner && (agentKind == .claude || !titleShowsSpinner)
        titleShowsSpinner = title.showsSpinner
        guard let agent else { return }
        let next = if isRunningAgain {
            agent.afterTitleSpinnerStarted(now: now)
        } else if title.showsReady {
            agent.afterTitleShowedReady(now: now)
        } else {
            agent
        }
        if next != agent { self.agent = next }
    }

    func received(_ event: HookEvent, isWatched: Bool, now: Date = .now) {
        guard !isFromNestedSession(event) else { return }
        keepsTitle = false
        if event.agent != agentKind { agentKind = event.agent }
        let next = AgentStatus.next(after: agent, event: event, now: now)
        if next != agent { agent = next }
        statusSession = next == nil ? nil : event.sessionID
        if isWatched { markSeen() }
        var tasks = tasks
        tasks.received(event)
        if tasks != self.tasks { self.tasks = tasks }
        if Self.endsNote(event) { noteChanged(to: "") }
        if let topic = event.topic?.firstLine { noteChanged(to: topic) }
        let session = Self.resumableSession(after: event)
        // The first prompt names a session that has no title of its own.
        if resumable == nil, session != nil, let name = event.prompt?.firstLine { title = name }
        if session != resumable { resumable = session }
    }

    /// An agent can start another one, for example in a script. It has the same pane but is not what the user sees.
    private func isFromNestedSession(_ event: HookEvent) -> Bool {
        guard agent != nil, let statusSession, statusSession != event.sessionID else { return false }
        return event.name != HookEvent.Name.sessionStart.rawValue || event.source == "startup"
    }

    /// What an agent said about its work holds for one turn.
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

    private static func resumableSession(after event: HookEvent) -> AgentSession? {
        switch HookEvent.Name(rawValue: event.name) {
        case .sessionEnd: nil
        case .sessionStart where ["startup", "clear"].contains(event.source): nil
        default: UUID(uuidString: event.sessionID).map { AgentSession(agent: event.agent, id: $0) }
        }
    }

    /// Nil when no program asks, or when the user sees it.
    func passwordAsked(_ prompt: String?, now: Date = .now) {
        guard prompt != passwordRequest?.detail else { return }
        passwordRequest = prompt.map { AgentStatus(phase: .waiting(.password), since: now, detail: $0) }
    }

    func markSeen() {
        guard agent?.isSeen == false else { return }
        agent?.isSeen = true
    }

    /// An agent reports no end when it is killed; the shell prompt coming back shows it.
    func commandFinished() {
        noteChanged(to: "")
        passwordAsked(nil)
        keepsTitle = false
        guard agent != nil else { return }
        agent = nil
        statusSession = nil
        tasks = TaskList()
        resumable = nil
    }
}

/// A terminal title without the status that an agent puts in front of it.
struct TerminalTitle: Equatable {
    /// Empty for a title that only shows the status.
    private(set) var text: String
    private(set) var showsSpinner = false
    private(set) var showsReady = false
    /// Whether it starts like the titles of an agent.
    private(set) var hasSymbol = false

    var isOnlyStatus: Bool { hasSymbol && text.isEmpty }

    init(_ raw: String) {
        text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let symbol = text.unicodeScalars.first else { return }
        if Self.isSpinner(symbol) || symbol == "✳" {
            hasSymbol = true
            showsSpinner = Self.isSpinner(symbol)
            text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
        } else if text.contains(/^[◇✦✋⏲]\x{FE0F}?  \S/) {
            // Gemini: "✦  Working… (folder)", "⏲  Working…", "✋  Action Required", "◇  Ready".
            hasSymbol = true
            showsSpinner = symbol == "✦" || symbol == "⏲"
            showsReady = symbol == "◇"
            text = ""
        } else if text.contains(/^\[ [!.] \] Action Required/) {
            // Codex, blinking.
            hasSymbol = true
            text = ""
        }
    }

    /// Claude Code 2.1.358 alternates ◐ and ◑; other versions and Codex use braille dots.
    private static func isSpinner(_ symbol: Unicode.Scalar) -> Bool {
        ("◐" ... "◓").contains(symbol) || ("\u{2801}" ... "\u{28FF}").contains(symbol)
    }
}
