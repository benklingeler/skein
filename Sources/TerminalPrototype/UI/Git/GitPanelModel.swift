import Foundation
import Observation

/// What the git panel shows of a repository: a page, and beside it the file or commit that was chosen there.
@Observable
final class GitPanelModel {
    enum Page: Equatable {
        case changes, branches, history
        /// The form that asks to merge the branch.
        case request

        static let tabs: [Page] = [.changes, .branches, .history]

        var title: String {
            switch self {
            case .changes: "Changes"
            case .branches: "Branches"
            case .history: "History"
            case .request: "New Request"
            }
        }
    }

    enum Detail: Equatable {
        /// A file that is not committed yet, by its path.
        case file(GitChange.ID)
        case commit(GitCommit)
    }

    /// What the name of a branch is asked for.
    enum Naming: Equatable {
        case rename(GitBranch)
        /// A new branch, from the current commit if there is no start.
        case branch(start: String?, title: String)
        /// Commits that the host does not take on this branch go to a new one.
        case commits
    }

    /// The width of both columns, as the window has room for them.
    struct Columns: Equatable {
        var list: CGFloat = 400
        var detail: CGFloat = 680
        /// Whether the detail takes the place of the list.
        var isNarrow = false
    }

    let repository: GitRepository
    var page: Page {
        didSet { if page != oldValue { (detail, naming) = (nil, nil) } }
    }
    var detail: Detail?
    var naming: Naming?
    var columns = Columns()

    /// Nil until they were read for the first time.
    private(set) var branches: [GitBranch]?
    private(set) var commits: [GitCommit]?
    private(set) var stashes: [GitStash] = []
    /// The commits that are only on this Mac.
    private(set) var unpushed: Set<String> = []
    /// How much of the history is read. The user can ask for more.
    private(set) var historyLength = 100

    init(repository: GitRepository, page: Page = .changes) {
        self.repository = repository
        self.page = page
    }

    /// What went wrong, unless the page says it already and has what helps.
    var trouble: GitTrouble? {
        let hasConflicts = page == .changes && repository.state.operation != nil && !repository.status.conflicts.isEmpty
        return hasConflicts && repository.trouble?.failure.reason == .conflicts ? nil : repository.trouble
    }

    // MARK: - Reading

    /// What decides whether the page has to be read again.
    var reading: [Int] {
        [GitPanelModel.Page.tabs.firstIndex(of: page) ?? -1, repository.looks, historyLength]
    }

    func read() async {
        switch page {
        case .changes:
            let new = repository.status.stashes > 0 ? await repository.stashes() : []
            if !Task.isCancelled, stashes != new { stashes = new }
        case .branches:
            let new = await repository.branches()
            if !Task.isCancelled, branches != new { branches = new }
        case .history:
            async let history = repository.history(historyLength)
            async let waiting = repository.unpushed()
            let (new, local) = await (history, waiting)
            guard !Task.isCancelled else { return }
            if commits != new { commits = new }
            if unpushed != local { unpushed = local }
        case .request: break
        }
    }

    var hasMoreHistory: Bool { commits.map { $0.count >= historyLength } ?? false }
    func readMoreHistory() { historyLength += 200 }

    // MARK: - Detail

    /// The file that the detail shows. Nil once it is committed or discarded.
    var file: GitChange? {
        guard case let .file(id) = detail else { return nil }
        return repository.status.changes.first { $0.id == id }
    }

    var commit: GitCommit? {
        guard case let .commit(commit) = detail else { return nil }
        return commit
    }

    var hasDetail: Bool { file != nil || commit != nil }

    /// Escape goes back one step. False if there is none left.
    func goBack() -> Bool {
        if naming != nil {
            naming = nil
        } else if hasDetail {
            detail = nil
        } else if page == .request {
            page = .changes
        } else {
            return false
        }
        return true
    }

    /// Shows the file or commit after the chosen one, or the one before it. False if the page has no such list.
    func move(by step: Int) -> Bool {
        switch page {
        case .changes:
            // In a message with several lines, the arrows are for the text.
            guard !repository.draft.contains("\n"), let next = Self.item(after: file, step, in: files) else { return false }
            detail = .file(next.id)
        case .history:
            guard let next = Self.item(after: commit, step, in: commits ?? []) else { return false }
            detail = .commit(next)
        case .branches, .request: return false
        }
        return true
    }

    private static func item<Item: Identifiable>(after current: Item?, _ step: Int, in items: [Item]) -> Item? {
        guard let index = items.firstIndex(where: { $0.id == current?.id }) else { return items.first }
        return items[min(max(index + step, 0), items.count - 1)]
    }

    /// Goes to the page beside this one, and from the last to the first.
    func turnPage(by step: Int) {
        let index = Page.tabs.firstIndex(of: page) ?? 0
        page = Page.tabs[(index + step + Page.tabs.count) % Page.tabs.count]
    }

    // MARK: - Next commit

    /// What the user chose and git does not know yet, with the number of the click. It shows at once, and the next click
    /// goes on from there.
    private var waiting: [GitChange.ID: (isChosen: Bool, click: Int)] = [:]
    @ObservationIgnored private var clicks = 0
    /// The commit after which the user took all files out of the next one. Git knows no difference between that and
    /// files that nobody chose yet, which the next commit takes all.
    private var emptiedAt: String?
    private var place: String { repository.status.commit ?? "start" }

    /// The files in the order of the list.
    private var files: [GitChange] { repository.status.conflicts + choices }
    /// What a commit can take. A conflict has to be resolved first.
    var choices: [GitChange] { repository.status.changes.filter { !$0.isConflict } }
    private var takesAll: Bool { waiting.isEmpty && repository.status.staged.isEmpty && emptiedAt != place }

    /// Whether the next commit takes a file, or only a part of it.
    func mark(of change: GitChange) -> CheckButton.Mark { mark(of: change, takesAll: takesAll) }

    /// All of them at once, because finding out whether it takes all goes through the list.
    private var marks: [CheckButton.Mark] {
        let takesAll = takesAll
        return choices.map { mark(of: $0, takesAll: takesAll) }
    }

    private func mark(of change: GitChange, takesAll: Bool) -> CheckButton.Mark {
        if let new = waiting[change.id] { return new.isChosen ? .on : .off }
        if takesAll { return .on }
        return change.staged == nil ? .off : change.isPartlyStaged ? .mixed : .on
    }

    var markOfAll: CheckButton.Mark {
        let marks = marks
        return marks.allSatisfy { $0 == .on } ? .on : marks.allSatisfy { $0 == .off } ? .off : .mixed
    }

    var chosen: [GitChange] { zip(choices, marks).filter { $1 != .off }.map(\.0) }

    func toggle(_ change: GitChange) {
        if takesAll {
            // Git only knows the files that are chosen.
            choose(choices.filter { $0.id != change.id }, leavingOut: [change])
        } else if mark(of: change) == .on {
            choose([], leavingOut: [change])
        } else {
            choose([change])
        }
    }

    func toggleAll() {
        if markOfAll == .on { choose([], leavingOut: choices) } else { choose(choices) }
    }

    private func choose(_ new: [GitChange], leavingOut old: [GitChange] = []) {
        let known = old.filter { $0.staged != nil || waiting[$0.id]?.isChosen == true }
        clicks += 1
        let click = clicks
        for change in new { waiting[change.id] = (true, click) }
        for change in old { waiting[change.id] = (false, click) }
        if chosen.isEmpty { emptiedAt = place }
        let changes = [
            known.isEmpty ? nil : repository.include(known, false), new.isEmpty ? nil : repository.include(new, true),
        ]
        Task {
            for change in changes { _ = await change?.value }
            waiting = waiting.filter { $0.value.click > click }
            if waiting.isEmpty, !repository.status.staged.isEmpty { emptiedAt = nil }
        }
    }

    var message: String { repository.draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var canCommit: Bool {
        !message.isEmpty && !chosen.isEmpty && !repository.isBusy && repository.state.operation == nil
            && repository.status.conflicts.isEmpty
    }

    func commit(andSync: Bool) {
        guard canCommit else { return }
        if andSync {
            repository.commitAndSync(message, files: chosen)
        } else {
            repository.commit(message, files: chosen)
        }
    }
}
