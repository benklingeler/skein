import Foundation
import Observation

/// The question in the line of one terminal, such as "# find large files", and what became of it. The answer goes
/// into the line and never runs by itself.
@Observable
final class CommandQuestion {
    enum State: Equatable {
        case none
        /// The line starts like a question. The name is the assistant that would get it.
        case offered(String)
        case waiting(String)
        case answered(String)
        case failed(String)
    }

    private(set) var state = State.none
    /// Counts the hints, because each one looks for its place once and then stays there.
    private(set) var number = 0
    /// How many characters stand before the cursor. The hint is under the start of the line.
    var typedCount: Int { line.cursor }

    @ObservationIgnored private let services: ShellServices
    @ObservationIgnored private let edit: (ShellEdit) -> Void
    @ObservationIgnored private var line = ShellLine(id: 0, text: "", cursor: 0)
    @ObservationIgnored private var asking: Task<Void, Never>?
    /// The command on its way into the line, until the shell reports it there.
    @ObservationIgnored private var suggestion: Suggestion?

    init(services: ShellServices, edit: @escaping (ShellEdit) -> Void) {
        self.services = services
        self.edit = edit
    }

    /// What stands behind the sign that starts a question.
    static func question(in line: String) -> String? {
        let line = line.trimmingCharacters(in: .whitespaces)
        return line.hasPrefix("#") ? line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces) : nil
    }

    func lineChanged(to line: ShellLine) {
        let hasNewText = line.text != self.line.text
        self.line = line
        guard hasNewText else { return }
        if let suggestion, line.text == suggestion.command {
            self.suggestion = nil
            show(.answered(suggestion.explanation))
        } else if Self.question(in: line.text) != nil, let assistant = services.assistant?.assistant {
            stop()
            if case .offered = state { return }
            show(.offered(assistant.title))
        } else {
            close()
        }
    }

    /// Asks for a command that takes the place of the line with this number.
    func ask(_ question: String, line id: Int, environment: [String: String]) {
        stop()
        guard let (assistant, program) = services.assistant else {
            return show(.failed(services.settings.assistant == .automatic
                    ? "Install claude, codex, gemini, agy or ollama to let one of them write commands."
                    : "\(services.settings.assistant.rawValue) is not installed."))
        }
        show(.waiting(assistant.title))
        asking = Task { [weak self] in
            do throws(CommandAssistant.Failure) {
                let suggestion = try await assistant.answer(to: question, program: program, environment: environment)
                guard !Task.isCancelled, let self else { return }
                self.suggestion = suggestion
                edit(.set(suggestion.command, line: id))
            } catch {
                guard !Task.isCancelled else { return }
                self?.show(.failed(error.message(from: assistant)))
            }
        }
    }

    /// Puts a command that needs no assistant in the place of the line with this number.
    func answer(_ suggestion: Suggestion, line id: Int) {
        stop()
        self.suggestion = suggestion
        edit(.set(suggestion.command, line: id))
    }

    func close() {
        stop()
        if state != .none { state = .none }
    }

    private func stop() {
        asking?.cancel()
        asking = nil
        suggestion = nil
    }

    private func show(_ state: State) {
        number += 1
        self.state = state
    }

    /// Whether Escape had something to end here.
    func escape() -> Bool {
        switch state {
        case .none, .offered: return false
        case .waiting, .answered, .failed:
            close()
            return true
        }
    }
}
