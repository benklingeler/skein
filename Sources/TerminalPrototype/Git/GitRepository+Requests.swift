import Foundation

/// Asking to merge a branch.
extension GitRepository {
    /// What stands in the form before anyone writes. The words come from the commits, and the text from the template
    /// that the project may have.
    func requestDraft(target: String? = nil) async -> RequestDraft {
        let branch = state.headName
        let target = target ?? state.defaultBranch ?? "main"
        let commits = await commits(since: target)
        let template = Self.template(in: folder.root, for: pages?.kind)
        let title = commits.count == 1 ? commits[0].subject : Self.title(of: branch)
        let list = commits.reversed().map { "- \($0.subject)" }.joined(separator: "\n")
        return RequestDraft(
            branch: branch, target: target, title: title,
            text: template ?? (commits.count == 1 ? commits[0].body : list)
        )
    }

    /// The commits of the branch that another one does not have, the latest first.
    private func commits(since target: String) async -> [GitCommit] {
        guard let program = service.program, let remote = state.remote else { return [] }
        return await GitCommit.list(program.answer(
            GitCommit.arguments + ["--max-count=50", "--no-merges", "refs/remotes/\(remote.name)/\(target)..HEAD"],
            in: folder.root
        ) ?? "")
    }

    /// Turns "feature/new-header" into "New header".
    static func title(of branch: String) -> String {
        let words = (branch.split(separator: "/").last ?? "").replacing(#/[-_]+/#, with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    private static func template(in root: String, for kind: HostKind?) -> String? {
        let files = kind == .gitlab
            ? [".gitlab/merge_request_templates/Default.md", ".gitlab/merge_request_templates/default.md"]
            : [
                ".github/PULL_REQUEST_TEMPLATE.md", ".github/pull_request_template.md", "PULL_REQUEST_TEMPLATE.md",
                "pull_request_template.md", "docs/PULL_REQUEST_TEMPLATE.md", "docs/pull_request_template.md",
            ]
        return files.lazy.compactMap { try? String(contentsOfFile: root + "/" + $0, encoding: .utf8) }.first
    }

    /// The branches on the host that can take the commits.
    func targets() async -> [String] {
        guard let program = service.program, let remote = state.remote else { return [] }
        let output = await program.answer(
            ["for-each-ref", "--sort=-committerdate", "--format=%(refname:lstrip=3)", "refs/remotes/\(remote.name)"],
            in: folder.root
        ) ?? ""
        let names = output.split(separator: "\n").map(String.init).filter { $0 != "HEAD" && $0 != state.remoteBranch }
        return names.filter { $0 == state.defaultBranch } + names.filter { $0 != state.defaultBranch }
    }

    /// Whether the account can create the request here, without the browser.
    var canCreateRequest: Bool { account?.hasToken == true }

    /// The repository that this one is a copy of, as far as the host tells.
    func original() async -> String? {
        guard let account, account.hasToken, let path = pages?.path else { return nil }
        return try? await service.accounts.ask(account) { try await $0.repository(at: path)?.parent }
    }

    /// Pushes what the host does not have yet, then asks to merge the branch.
    @discardableResult
    func createRequest(_ draft: RequestDraft) -> Task<Bool, Never> {
        run(.asking, remedies: hostRemedies) { [self] git in
            guard let account, let pages else { return nil }
            let now = try await git.state()
            if now.status.upstream == nil || now.status.isUpstreamGone || now.status.ahead > 0 { try await push(git, now) }
            var draft = draft
            draft.branch = try await git.state().remoteBranch ?? draft.branch
            let request = try await service.accounts.ask(account) { [draft] in
                try await $0.createRequest(draft, in: pages.path)
            }
            set(request)
            newRequest = nil
            askHostSoon()
            return GitNotice(
                text: "\(pages.kind.requestName) \(pages.kind.requestSign)\(request.number) is created",
                action: .init(title: "Open") { [service] in service.openPage(request.page) }
            )
        }
    }
}
