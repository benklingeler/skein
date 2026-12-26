import AppKit
import SwiftUI
import Testing
@testable import TerminalPrototype

/// What a repository knows from its host: the request to merge the branch, and the checks.
@Suite(.takesTurns)
struct GitHostStateTests {
    private let host = FakeHost.gitlab([("acme", "Acme")])
    private let project = "projects/acme%2Fshop"

    /// The repository "shop" with a connected account.
    private func shop() async throws -> (GitSandbox, GitRepository) {
        host["GET \(project)"] = #"{"id": 5, "path_with_namespace": "acme/shop", "default_branch": "main"}"#
        let sandbox = try GitSandbox(accounts: AccountStore(vault: MemoryVault(), transport: host.transport))
        try await sandbox.service.accounts.connect(
            HostAccount(kind: .gitlab, host: "gitlab.com", username: "", keeper: .keychain), token: "t0ken"
        )
        return try await (sandbox, sandbox.shop())
    }

    /// The same on a branch with one commit, which the host has too.
    private func branch() async throws -> (GitSandbox, GitRepository) {
        let (sandbox, repository) = try await shop()
        #expect(await repository.createBranch("fix/the-list").value)
        try sandbox.write("x\n", to: "mine/x.txt")
        #expect(await repository.commitAndSync("Fix the list\n\nIt was wrong.").value)
        return (sandbox, repository)
    }

    private func merge(_ state: String, commit: String? = nil, pipeline: String? = nil) -> String {
        """
        {"iid": 12, "title": "Fix", "state": "\(state)", "target_branch": "main",
         "source_project_id": 5, "sha": \(commit.map { "\"\($0)\"" } ?? "null"), "web_url": "https://gitlab.com/acme/shop/-/merge_requests/12",
         "head_pipeline": \(pipeline.map { "{\"status\": \"\($0)\"}" } ?? "null")}
        """
    }

    @Test func theBranchKnowsItsRequest() async throws {
        let (sandbox, repository) = try await shop()
        host["GET \(project)/pipelines?ref=main"] = #"[{"status": "success"}]"#
        await repository.askHost()
        #expect(repository.checks?.state == .passed && repository.request == nil && !repository.canAskForMerge)
        #expect(!host.asked.contains { $0.line.contains("merge_requests") }, "nobody merges the default branch")

        #expect(await repository.createBranch("fix").value)
        #expect(repository.checks == nil && !repository.canAskForMerge, "the host does not know the branch")
        try sandbox.write("x\n", to: "mine/x.txt")
        #expect(await repository.commitAndSync("Fix").value)
        host["GET \(project)/merge_requests"] = "[]"
        await repository.askHost()
        #expect(repository.request == nil && repository.canAskForMerge)

        host["GET \(project)/merge_requests"] = .init(200, "[\(merge("opened"))]")
        host["GET \(project)/merge_requests/12"] = .init(200, merge("opened", pipeline: "running"))
        await repository.askHost()
        #expect(repository.request?.number == 12 && repository.checks?.state == .running && !repository.canAskForMerge)

        // A token can be allowed to see the one and not the other.
        host["GET \(project)/merge_requests/12"] = .init(403)
        await repository.askHost()
        #expect(repository.request?.number == 12 && repository.checks == nil)
        host["GET \(project)/merge_requests"] = .init(0)
        await repository.askHost()
        #expect(repository.request?.number == 12, "without an answer, what was known stays")
    }

    @Test func aSlowAnswerDoesNotReplaceANewerOne() async throws {
        let (sandbox, repository) = try await branch()
        host["GET \(project)/merge_requests"] = .init(200, "[]", after: .seconds(1))
        let old = Task { await repository.askHost() }
        try await sandbox.wait { host.asked.contains { $0.line.contains("merge_requests") } }
        host["GET \(project)/merge_requests"] = .init(200, "[\(merge("opened"))]")
        await repository.askHost()
        await old.value
        #expect(repository.request?.number == 12)
    }

    @Test func aMergedBranchIsFinished() async throws {
        let (sandbox, repository) = try await branch()
        host["GET \(project)/merge_requests"] = .init(200, "[\(merge("merged", commit: repository.status.commit))]")
        try await sandbox.git("push", "--quiet", "origin", "--delete", "fix/the-list", in: "other")
        await repository.askHost()
        #expect(repository.request?.state == .merged && repository.isFinished && !repository.canAskForMerge)
        #expect(repository.state.step == .finish, "the host deleted the branch, which only a fetch shows")
        repository.takeStep(publish: {}, ask: { _ in Issue.record("nothing can get lost") })
        try await sandbox.wait { repository.status.branch == "main" && !repository.isBusy }
        #expect(repository.notice?.text == "On main, fix/the-list is deleted" && repository.notice?.action != nil)
    }

    @Test func anOldRequestSaysNothingAboutNewCommits() async throws {
        let (sandbox, repository) = try await branch()
        host["GET \(project)/merge_requests"] = .init(200, "[\(merge("merged", commit: repository.status.commit))]")
        await repository.askHost()
        #expect(repository.isFinished)
        try sandbox.write("y\n", to: "mine/y.txt")
        #expect(await repository.commitAndSync("One more").value)
        await repository.askHost()
        #expect(repository.request == nil && !repository.isFinished && repository.canAskForMerge)
    }

    @Test func aBranchWithOwnCommitsIsNotDeletedWithoutAQuestion() async throws {
        let (sandbox, repository) = try await branch()
        try await sandbox.git("push", "--quiet", "origin", "--delete", "fix/the-list", in: "other")
        #expect(await repository.fetch().value)
        var questions: [Question] = []
        repository.takeStep(publish: {}, ask: { questions.append($0) })
        let question = try #require(questions.first)
        #expect(question.title == "Delete “fix/the-list” on this Mac?" && question.confirm == "Finish Branch")
        #expect(repository.status.branch == "fix/the-list" && !repository.isBusy)
        question.act()
        try await sandbox.wait { repository.status.branch == "main" && !repository.isBusy }
        let undo = try #require(repository.notice?.action)
        undo.act()
        #expect(await repository.fetch().value)
        #expect(await repository.branches().map(\.name).contains("fix/the-list"))
    }

    @Test func theFormStartsWithTheCommits() async throws {
        let (sandbox, repository) = try await branch()
        var draft = await repository.requestDraft()
        #expect(draft == RequestDraft(branch: "fix/the-list", target: "main", title: "Fix the list", text: "It was wrong."))
        try sandbox.write("y\n", to: "mine/y.txt")
        #expect(await repository.commitAndSync("Sort it").value)
        draft = await repository.requestDraft()
        #expect(draft.title == "The list" && draft.text == "- Fix the list\n- Sort it", "the oldest first")
        try sandbox.write("## Why\n", to: "mine/.gitlab/merge_request_templates/Default.md")
        #expect(await repository.requestDraft().text == "## Why\n")

        try await sandbox.git("push", "--quiet", "origin", "HEAD:refs/heads/next", in: "other")
        #expect(await repository.fetch().value)
        #expect(await repository.targets() == ["main", "next"], "without the branch itself")
        #expect(GitRepository.title(of: "feature/new-header_two") == "New header two")
        #expect(GitRepository.title(of: "main") == "Main" && GitRepository.title(of: "") == "")
    }

    @Test func aRequestTakesTheLatestCommits() async throws {
        let (sandbox, repository) = try await branch()
        try sandbox.write("y\n", to: "mine/y.txt")
        #expect(await repository.commit("Sort it").value)
        repository.newRequest = RequestDraft(branch: "fix/the-list", target: "main", title: "Fix the list", isDraft: true)
        let draft = try #require(repository.newRequest)
        host["POST \(project)/merge_requests"] = .init(403, #"{"message": "403 Forbidden"}"#)
        #expect(await repository.createRequest(draft).value == false)
        #expect(repository.trouble?.remedies.map(\.title) == ["Accounts…"] && repository.newRequest == draft)

        // The form is open meanwhile, and its fields lose what they show.
        let form = NSHostingView(rootView: RequestForm(model: GitPanelModel(repository: repository, page: .request)))
        form.frame = NSRect(x: 0, y: 0, width: 400, height: 560)
        let window = NSWindow(contentRect: form.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = form
        defer { window.close() }
        form.layoutSubtreeIfNeeded()

        host["POST \(project)/merge_requests"] = .init(201, merge("opened"))
        #expect(await repository.createRequest(draft).value)
        form.layoutSubtreeIfNeeded()
        #expect(repository.state.step == .fetch, "what was not pushed yet is there now")
        #expect(repository.request?.number == 12 && repository.newRequest == nil && repository.trouble == nil)
        #expect(repository.notice?.text == "Merge Request !12 is created" && repository.notice?.action?.title == "Open")
        #expect(host.body(of: "POST \(project)/merge_requests") == .object([
            "source_branch": "fix/the-list", "target_branch": "main", "title": "Draft: Fix the list", "description": "",
        ]))
    }

    @Test func aCopyKnowsItsOriginal() async throws {
        let (_, repository) = try await shop()
        #expect(await repository.original() == nil)
        host["GET \(project)"] = #"{"path_with_namespace": "acme/shop", "forked_from_project": {"path_with_namespace": "zoo/shop"}}"#
        #expect(await repository.original() == "zoo/shop")
    }

    @Test func withoutAnAccountNobodyIsAsked() async throws {
        let sandbox = try GitSandbox(accounts: AccountStore(vault: MemoryVault(), transport: host.transport))
        let repository = try await sandbox.shop()
        await repository.askHost()
        #expect(host.asked.isEmpty && repository.lastQuestion == nil && !repository.canCreateRequest)
        #expect(await repository.original() == nil)
    }
}
