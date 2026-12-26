import Foundation
import Observation

/// What the window with all repositories shows of them.
@Observable
final class RepositoriesModel {
    enum Filter: CaseIterable {
        case all, changed, behind, ahead, local, trouble

        var title: String {
            switch self {
            case .all: "All"
            case .changed: "Changed"
            case .behind: "To Pull"
            case .ahead: "To Push"
            case .local: "Only Here"
            case .trouble: "Problems"
            }
        }

        /// Said when none is left.
        var empty: String {
            switch self {
            case .all: "No repositories yet"
            case .changed: "Everything is committed"
            case .behind: "Nothing to pull"
            case .ahead: "Nothing to push"
            case .local: "Every repository is on a host"
            case .trouble: "Everything works"
            }
        }

        func takes(_ repository: GitRepository) -> Bool {
            let status = repository.status
            return switch self {
            case .all: true
            case .changed: !status.changes.isEmpty || repository.state.operation != nil
            case .behind: status.behind > 0
            case .ahead: status.ahead > 0 || repository.state.step == .publish
            case .local: repository.isRead && repository.problem == nil && repository.state.remote == nil
            case .trouble:
                repository.problem != nil || repository.trouble != nil || !status.conflicts.isEmpty
                    || repository.state.operation != nil
            }
        }
    }

    struct Row: Identifiable {
        let local: LocalRepository
        let repository: GitRepository
        /// The folder with projects that it is in.
        let root: String
        /// The folders between that one and the repository.
        let folders: [String]

        var id: String { repository.id }
        /// The path in a list of everything.
        var path: String { folders.map { $0 + "/" }.joined() }
        /// The path below the title of its section.
        var shortPath: String { folders.dropFirst().map { $0 + "/" }.joined() }
        var section: String { ([root] + folders.prefix(1)).joined(separator: "/") }
    }

    struct Section: Identifiable {
        let folder: String
        var rows: [Row]

        var id: String { folder }
    }

    let service: GitService
    var text = ""
    var filter = Filter.all
    var selection: Row.ID?

    init(service: GitService) {
        self.service = service
    }

    var list: RepositoryList { service.list }

    /// Looks for new repositories and reads the state of all.
    func refresh() async {
        if service.program == nil { service.findProgram() }
        await list.update()
        await list.readStates()
    }

    private var all: [Row] {
        let roots = list.folders.sorted { $0.count > $1.count }
        return list.repositories.map { local in
            let root = roots.first { local.id.hasPrefix($0 + "/") } ?? (local.id as NSString).deletingLastPathComponent
            return Row(
                local: local, repository: service.repository(local.folder), root: root,
                folders: local.id.dropFirst(root.count + 1).split(separator: "/").dropLast().map(String.init)
            )
        }
    }

    /// The filters that are offered. Problems only show when there are some.
    var filters: [(filter: Filter, count: Int)] {
        let all = all
        return Filter.allCases.map { filter in (filter, all.count { filter.takes($0.repository) }) }
            .filter { $0.filter != .trouble || $0.count > 0 || filter == .trouble }
    }

    /// Everything that fits the filter, by folder.
    var sections: [Section] {
        all.filter { filter.takes($0.repository) }.reduce(into: []) { sections, row in
            if let index = sections.firstIndex(where: { $0.folder == row.section }) {
                sections[index].rows.append(row)
            } else {
                sections.append(Section(folder: row.section, rows: [row]))
            }
        }
    }

    /// What fits the text, the best first.
    var found: [Row] {
        SearchRank.sort(all.filter { filter.takes($0.repository) }, by: text, name: \.repository.name, note: \.path)
    }

    /// The rows in the order in which the list shows them.
    var rows: [Row] { text.isEmpty ? sections.flatMap(\.rows) : found }

    var selected: Row? { rows.first { $0.id == selection } }

    /// Goes through the list with the arrows.
    func move(by step: Int) {
        let rows = rows
        guard !rows.isEmpty else { return }
        let index = rows.firstIndex { $0.id == selection }.map { min(max($0 + step, 0), rows.count - 1) }
        selection = rows[index ?? (step > 0 ? 0 : rows.count - 1)].id
    }
}
