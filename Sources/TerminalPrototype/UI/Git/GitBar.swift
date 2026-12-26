import SwiftUI

/// The bar at the bottom of the window. At its right end stands the repository of the terminal that has the keyboard,
/// with the branch, the changes and the next step. What git says stands left of it.
struct GitBar: View {
    static let height: CGFloat = 28

    struct Actions {
        let open: (GitPanelModel.Page) -> Void
        let sync: () -> Void
        /// Opens the request or the checks in the browser.
        let openRequest: () -> Void
        let menu: () -> NSMenu
        let openRepositories: () -> Void
        let createRepository: () -> Void
        let installGit: () -> Void
    }

    /// How much fits into the window.
    private enum Room: Int, Comparable {
        case little, some, much, all

        var branch: CGFloat { [0, 90, 150, 240][rawValue] }

        static func < (left: Room, right: Room) -> Bool { left.rawValue < right.rawValue }
    }

    let focus: GitFocus
    let actions: Actions

    private var showsNames: Bool { focus.store.services.settings.shows(.gitBranch) }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(.all)
            row(.much)
            row(.some)
            row(.little)
        }
        .font(.system(size: 12).monospacedDigit())
        .lineLimit(1)
        .foregroundStyle(Color.brandMuted)
        .padding(.horizontal, PaneAreaView.gap - BarButton<Text>.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
    }

    private func row(_ room: Room) -> some View {
        HStack(spacing: 1) {
            if focus.git.program != nil, let repository = focus.repository {
                BarMessage(repository: repository) { actions.open(.changes) }
            }
            // A row is only taken if all of this fits. The message gets what is left.
            HStack(spacing: 1) { items(room) }.fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    @ViewBuilder private func items(_ room: Room) -> some View {
        if focus.git.program == nil {
            BarButton(
                help: "Skein needs git to show repositories. This opens the installer of macOS.",
                action: actions.installGit
            ) {
                Image(systemName: "arrow.down.circle")
                Text("Install Git…")
            }
        } else {
            if let repository = focus.repository {
                items(of: repository, room)
            } else if focus.isKnown, focus.canBeRepository, showsNames {
                BarButton(
                    help: "Make this folder a repository, here and on GitHub or GitLab",
                    action: actions.createRepository
                ) {
                    Image(systemName: "plus")
                    Text("Create Repository…")
                }
            }
            BarButton(help: "All repositories on this Mac", action: actions.openRepositories) {
                Image(systemName: "square.stack.3d.up")
                if focus.repository == nil, focus.isKnown, room > .little { Text("Repositories") }
            }
        }
    }

    @ViewBuilder private func items(of repository: GitRepository, _ room: Room) -> some View {
        MenuButton(menu: actions.menu) { open in
            BarButton(help: repository.place, action: open) {
                if repository.isRead { HostMark(kind: repository.pages?.kind) } else { Image(systemName: "folder") }
                if room == .all { Text(repository.name).truncationMode(.middle).atMost(200) }
            }
        }
        if let problem = repository.problem {
            BarButton(help: [problem.title(), problem.advice()].compactMap(\.self).joined(separator: ". ")) {
                actions.open(.changes)
            } label: {
                Alarm()
                if room > .little { Text(problem.title()).foregroundStyle(Color.brandCoral) }
            }
        } else if repository.isRead {
            if room > .little, showsNames { branch(of: repository, room) }
            changes(of: repository, room)
            request(of: repository, room)
            NextStep(repository: repository, showsWords: room > .some, action: actions.sync)
        }
    }

    private func branch(of repository: GitRepository, _ room: Room) -> some View {
        let state = repository.state
        let isOnBranch = state.status.branch != nil || state.rebasedBranch != nil
        return BarButton(help: isOnBranch
            ? "The branch \(state.headName). Click to switch." : "The commit \(state.headName), on no branch") {
            actions.open(.branches)
        } label: {
            Image(systemName: isOnBranch ? "arrow.triangle.branch" : "smallcircle.filled.circle")
            Text(state.headName).truncationMode(.middle).atMost(room.branch)
        }
    }

    // MARK: - Changes

    @ViewBuilder private func changes(of repository: GitRepository, _ room: Room) -> some View {
        let conflicts = repository.status.conflicts.count
        let count = repository.status.changes.count
        if conflicts > 0 {
            alarm(GitRepository.count(conflicts, "conflict"), help: "Both sides changed the same lines.", room)
        } else if let operation = repository.state.operation {
            alarm(operation.title, help: "Git stopped in the middle and waits for you.", room)
        } else {
            let words = GitRepository.count(count, "change")
            BarButton(help: count == 0 ? "Everything is committed" : "\(words) since the last commit") {
                actions.open(.changes)
            } label: {
                Image(systemName: "plusminus")
                Text(room == .all ? (count == 0 ? "No changes" : words) : "\(count)")
            }
            .foregroundStyle(count == 0 ? Color.brandMuted : .brandText)
        }
    }

    private func alarm(_ text: String, help: String, _ room: Room) -> some View {
        BarButton(help: "\(text). \(help)") { actions.open(.changes) } label: {
            Alarm()
            if room > .some { Text(text).foregroundStyle(Color.brandCoral) }
        }
    }

    // MARK: - Request

    @ViewBuilder private func request(of repository: GitRepository, _ room: Room) -> some View {
        let checks = repository.checks
        if let request = repository.request, let kind = repository.pages?.kind {
            let number = "\(kind.requestSign)\(request.number)"
            BarButton(help: """
            \(kind.requestName) \(number): \(request.title)
            \(request.state.title)\(checks.map { ", checks \($0.state.title)" } ?? "")
            """, action: actions.openRequest) {
                if let checks, request.isOpen { ChecksGlyph(state: checks.state) } else {
                    Image(systemName: request.state == .merged ? "arrow.triangle.merge" : "arrow.triangle.pull")
                }
                if room > .little { Text(verbatim: number) }
            }
        } else if repository.canAskForMerge, let kind = repository.pages?.kind {
            BarButton(help: "Ask to merge \(repository.state.headName)") { actions.open(.request) } label: {
                if let checks { ChecksGlyph(state: checks.state) } else { Image(systemName: "arrow.triangle.pull") }
                if room == .all { Text("\(kind.requestName)…") }
            }
        } else if let checks {
            BarButton(
                help: "Checks of the last commit on \(repository.hostName): \(checks.state.title)",
                action: actions.openRequest
            ) {
                ChecksGlyph(state: checks.state)
                if room == .all { Text("Checks \(checks.state.title)") }
            }
        }
    }
}

/// What git said last: something that did not work, or something that did.
private struct BarMessage: View {
    let repository: GitRepository
    let open: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            if let trouble = repository.trouble {
                BarButton(help: [trouble.title, trouble.advice].compactMap(\.self).joined(separator: ". "), action: open) {
                    Alarm()
                    Text(trouble.headline).foregroundStyle(Color.brandCoral)
                }
                if let remedy = trouble.remedies.first {
                    TextButton(title: remedy.title, help: remedy.help, size: .small, action: remedy.act)
                }
                IconButton(label: "Hide", symbol: "xmark", action: repository.dismiss)
            } else if let notice = repository.notice {
                NoticeText(notice: notice)
            }
        }
        .fades(with: [repository.trouble?.id, repository.notice?.id])
        .padding(.trailing, 6)
        // As wide as there is room. It asks for less, so that a long text does not take the words of the others.
        .frame(idealWidth: hasText ? 200 : 0, maxWidth: .infinity, alignment: .trailing)
    }

    private var hasText: Bool { repository.trouble != nil || repository.notice != nil }
}
