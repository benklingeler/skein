import AppKit
import Testing
@testable import TerminalPrototype

@Suite(.takesTurns)
struct GitPanelModelTests {
    private func model(_ files: [String]) async throws -> (GitSandbox, GitPanelModel) {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        for file in files { try sandbox.write("x\n", to: "mine/\(file)") }
        await repository.refresh()
        return (sandbox, GitPanelModel(repository: repository))
    }

    private func marks(_ model: GitPanelModel) -> [CheckButton.Mark] { model.choices.map(model.mark) }

    @Test func aRowSaysWhatIsSpecialAboutAFile() {
        var part = GitChange(path: "part", unstaged: .modified)
        #expect(part.word == nil && part.canOpen)
        part.isSubmodule = true
        #expect(part.word == "at another commit" && !part.canOpen)
        var conflict = GitChange(path: "a.txt", unstaged: .conflict)
        #expect(conflict.word == "conflict")
        conflict.isDeletedOnOneSide = true
        #expect(conflict.word == "deleted on one side")
    }

    @Test func filesAreChosenForTheNextCommit() async throws {
        let (sandbox, model) = try await model(["a.txt", "b.txt", "c.txt"])
        #expect(marks(model) == [.on, .on, .on] && model.markOfAll == .on, "with nothing chosen, all go into it")
        #expect(!model.canCommit, "the message is missing")
        model.repository.draft = " \n"
        #expect(!model.canCommit)
        model.repository.draft = "One file"
        #expect(model.canCommit)

        // Each click shows at once, also while git is still busy with the one before.
        model.toggle(model.choices[1])
        #expect(marks(model) == [.on, .off, .on] && model.markOfAll == .mixed)
        #expect(model.chosen.map(\.path) == ["a.txt", "c.txt"])
        model.toggle(model.choices[0])
        #expect(marks(model) == [.off, .off, .on])
        await settle(model)
        #expect(marks(model) == [.off, .off, .on] && staged(model) == ["c.txt"], "git and the list say the same")
        model.toggle(model.choices[2])
        #expect(model.markOfAll == .off && !model.canCommit, "nothing chosen by hand is not the same as all")
        await settle(model)
        #expect(marks(model) == [.off, .off, .off] && staged(model).isEmpty)

        model.toggleAll()
        #expect(model.markOfAll == .on)
        model.toggleAll()
        #expect(model.markOfAll == .off)
        model.toggle(model.choices[1])
        #expect(marks(model) == [.off, .on, .off] && model.canCommit)
        model.commit(andSync: false)
        try await sandbox.wait { model.repository.status.changes.count == 2 && !model.repository.isBusy }
        #expect(model.repository.status.changes.map(\.path) == ["a.txt", "c.txt"])
        #expect(marks(model) == [.on, .on], "the next commit starts from the beginning")
    }

    /// Waits until git did everything that was chosen.
    private func settle(_ model: GitPanelModel) async {
        _ = await model.repository.run(.choosing, isQuick: true) { _ in nil }.value
        await Task.yield()
    }

    private func staged(_ model: GitPanelModel) -> [String] { model.repository.status.staged.map(\.path) }

    @Test func theOnlyFileCanBeLeftOut() async throws {
        let (sandbox, model) = try await model(["a.txt"])
        defer { withExtendedLifetime(sandbox) {} }
        model.toggle(model.choices[0])
        await settle(model)
        #expect(marks(model) == [.off] && model.chosen.isEmpty)
        model.toggle(model.choices[0])
        await settle(model)
        #expect(marks(model) == [.on] && staged(model) == ["a.txt"])
    }

    @Test func aChoiceThatGitDidNotTakeIsTakenBack() async throws {
        let (sandbox, model) = try await model(["a.txt", "b.txt"])
        try sandbox.write("", to: "mine/.git/index.lock")
        model.toggle(model.choices[0])
        #expect(marks(model) == [.off, .on])
        await settle(model)
        #expect(marks(model) == [.on, .on] && model.repository.trouble?.failure.reason == .locked)
    }

    @Test func aFileCanBeChosenInParts() async throws {
        let (sandbox, model) = try await model(["a.txt"])
        try await sandbox.git("add", "a.txt", in: "mine")
        try sandbox.write("y\n", to: "mine/a.txt")
        await model.repository.refresh()
        #expect(marks(model) == [.mixed] && model.markOfAll == .mixed)
        model.toggle(model.choices[0])
        await settle(model)
        #expect(marks(model) == [.on] && model.choices.first?.isPartlyStaged == false)
    }

    @Test func escapeGoesBackStepByStep() async throws {
        let (_, model) = try await model(["a.txt", "b.txt"])
        #expect(model.move(by: 1) && model.file?.path == "a.txt")
        #expect(model.move(by: 1) && model.file?.path == "b.txt")
        #expect(model.move(by: 1) && model.file?.path == "b.txt", "the last one is the end")
        model.naming = .commits
        #expect(model.goBack() && model.naming == nil && model.hasDetail)
        #expect(model.goBack() && !model.hasDetail)
        #expect(!model.goBack(), "now the panel closes")
        model.page = .request
        #expect(model.goBack() && model.page == .changes)

        model.repository.draft = "One line"
        #expect(model.move(by: -1))
        model.repository.draft = "Two\nlines"
        #expect(!model.move(by: 1), "the arrows are for the text")
        model.turnPage(by: -1)
        #expect(model.page == .history && !model.hasDetail)
        model.turnPage(by: 1)
        #expect(model.page == .changes)
    }

    @Test func aFileThatIsCommittedClosesItsDetail() async throws {
        let (sandbox, model) = try await model(["a.txt"])
        defer { withExtendedLifetime(sandbox) {} }
        #expect(model.move(by: 1) && model.hasDetail)
        #expect(await model.repository.commit("A").value)
        #expect(!model.hasDetail)
        model.page = .history
        await model.read()
        #expect(model.commits?.map(\.subject) == ["A", "First"] && model.unpushed.count == 1 && !model.hasMoreHistory)
        #expect(model.move(by: 1) && model.commit?.subject == "A")
        model.page = .branches
        await model.read()
        #expect(model.commit == nil && model.branches?.map(\.name) == ["main"] && !model.move(by: 1))
    }

    @Test func conflictsAreToldOnceAndOnlyWhileThereAreSome() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try await sandbox.otherPushes("one\ntheirs\nthree\n")
        try sandbox.write("one\nmine\nthree\n", to: "mine/list.txt")
        #expect(await repository.commit("Mine").value)
        #expect(await repository.sync()?.value == false)
        let model = GitPanelModel(repository: repository)
        #expect(model.trouble == nil, "the page has them")
        model.page = .branches
        #expect(model.trouble?.failure.reason == .conflicts)

        // Someone goes on in the terminal.
        try sandbox.write("one\nboth\nthree\n", to: "mine/list.txt")
        try await sandbox.git("add", "list.txt", in: "mine")
        await repository.refresh()
        #expect(repository.trouble == nil && repository.state.operation != nil)
    }
}

struct GitPanelTests {
    private let window = CGRect(x: 100, y: 50, width: 1200, height: 800)

    @Test func thePanelStandsAboveTheBarInTheCorner() {
        let place = GitPanel.place(in: window, isAboveBar: true, hasDetail: false)
        #expect(place.frame.maxX == window.maxX - PaneAreaView.gap)
        #expect(place.frame.minY == window.minY + GitBar.height + PaneAreaView.gap / 2)
        #expect(place.frame.size == CGSize(width: 400, height: 560) && !place.columns.isNarrow)
        let alone = GitPanel.place(in: window, isAboveBar: false, hasDetail: false)
        #expect(alone.frame.minY == window.minY + PaneAreaView.gap)
    }

    @Test func aFileOpensBesideTheList() {
        let place = GitPanel.place(in: window, isAboveBar: true, hasDetail: true)
        #expect(place.frame.width == 1081 && place.columns.detail == 680)
        #expect(place.frame.maxX == window.maxX - PaneAreaView.gap, "the list stays where it is")
    }

    @Test func aSmallWindowShowsOneAfterTheOther() {
        let small = CGRect(x: 0, y: 0, width: 640, height: 420)
        let list = GitPanel.place(in: small, isAboveBar: true, hasDetail: false)
        let file = GitPanel.place(in: small, isAboveBar: true, hasDetail: true)
        #expect(list.frame.width == 400 && file.columns.isNarrow && file.frame.width == 624)
        for place in [list, file] { #expect(small.contains(place.frame)) }
        let tiny = GitPanel.place(in: CGRect(x: 0, y: 0, width: 330, height: 300), isAboveBar: true, hasDetail: false)
        #expect(tiny.frame.width == 314)
    }
}

@Suite(.takesTurns)
struct SyncLabelTests {
    @Test func theButtonSaysWhatComesNext() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        var label = try #require(SyncLabel(repository))
        #expect(label.title == "Up to date" && label.isQuiet)
        #expect(label.help == "Click to look for new commits on GitLab")
        #expect(await repository.fetch().value)
        label = try #require(SyncLabel(repository))
        #expect(label.help == "Looked for new commits on GitLab a moment ago. Click to look again.")
        label = try #require(SyncLabel(repository, now: .now.addingTimeInterval(-7200)))
        #expect(label.help == "Looked for new commits on GitLab a moment ago. Click to look again.")

        try await sandbox.otherPushes("one\n")
        #expect(await repository.fetch().value)
        label = try #require(SyncLabel(repository))
        #expect(label.title == "Pull 1" && label.short == "1" && label.help == "1 new commit on GitLab")
        try sandbox.write("x\n", to: "mine/x.txt")
        #expect(await repository.commit("Mine").value)
        label = try #require(SyncLabel(repository))
        #expect(label.title == "Sync ↓1 ↑1" && label.help.hasPrefix("1 new commit on GitLab, 1 only on this Mac."))
        #expect(await repository.sync()?.value == true)
        try sandbox.write("y\n", to: "mine/y.txt")
        #expect(await repository.commit("Mine").value)
        label = try #require(SyncLabel(repository))
        #expect(label.title == "Push 1" && label.help == "1 commit is only on this Mac")

        #expect(await repository.createBranch("new").value)
        #expect(SyncLabel(repository)?.title == "Publish Branch")
        #expect(await repository.publish().value)
        try await sandbox.git("push", "--quiet", "origin", "--delete", "new", in: "other")
        #expect(await repository.fetch().value)
        #expect(SyncLabel(repository)?.title == "Finish Branch…")
        try await sandbox.git("remote", "remove", "origin", in: "mine")
        await repository.refresh()
        #expect(SyncLabel(repository)?.title == "Publish Repository…")
    }

    @Test func nothingIsOfferedInTheMiddleOfAConflict() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try await sandbox.otherPushes("theirs\n")
        try sandbox.write("mine\n", to: "mine/list.txt")
        #expect(await repository.commit("Mine").value)
        #expect(await repository.sync()?.value == false)
        #expect(SyncLabel(repository) == nil && repository.sync() == nil)
    }

    @Test func aFailedLookIsNotForgotten() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        #expect(SyncLabel(repository)?.title == "Up to date")
        try FileManager.default.removeItem(at: sandbox.folder.appending(path: "hosts"))
        #expect(await repository.fetch().value == false)
        #expect(repository.trouble?.remedies.map(\.title) == ["Accounts…"])
        repository.dismiss()
        #expect(SyncLabel(repository)?.title == "Not checked")
    }

    @Test func numbersHaveTheirWords() {
        #expect(GitRepository.count(1, "commit") == "1 commit" && GitRepository.count(0, "commit") == "0 commits")
        #expect(GitRepository.count(2, "repository") == "2 repositories")
    }
}

@Suite(.takesTurns)
struct RepositoryMenuTests {
    @Test func theMenuFitsTheRepository() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        func titles() -> [[String]] { repository.menu(publish: {}).map { $0.map(\.title) } }
        #expect(titles() == [["Open on GitLab", "Copy Web Address", "Copy Clone Address"], ["Fetch", "Show in Finder"]])
        #expect(await repository.createBranch("new").value)
        #expect(titles()[0].count == 3, "the host does not know the branch")
        #expect(await repository.publish().value)
        #expect(titles()[0] == ["Open on GitLab", "Open Branch on GitLab", "Copy Web Address", "Copy Clone Address"])
        var pages: [String] = []
        sandbox.service.openPage = { pages.append($0.absoluteString) }
        for action in repository.menu(publish: {})[0].prefix(2) { action.act() }
        #expect(pages == ["https://gitlab.com/acme/shop", "https://gitlab.com/acme/shop/-/tree/new"])

        try await sandbox.git("remote", "set-url", "origin", sandbox.path("hosts/gitlab.com/acme/shop.git"), in: "mine")
        await repository.refresh()
        #expect(titles()[0] == ["Copy Clone Address"], "a folder has no pages")
        try await sandbox.git("remote", "remove", "origin", in: "mine")
        await repository.refresh()
        #expect(titles()[0] == ["Publish Repository…"])
        var isPublished = false
        repository.takeStep(publish: { isPublished = true }, ask: { _ in })
        #expect(isPublished)
    }

    @Test func nothingIsOfferedBeforeGitToldTheState() async throws {
        let sandbox = try GitSandbox()
        try await sandbox.host("acme/shop")
        try await sandbox.clone(to: "mine")
        let repository = sandbox.service.repository(try #require(GitFolder(root: sandbox.path("mine"))))
        var isPublished = false
        repository.takeStep(publish: { isPublished = true }, ask: { _ in })
        #expect(!isPublished && repository.place == "mine")
        #expect(repository.menu(publish: {}).map { $0.map(\.title) } == [[], ["Fetch", "Show in Finder"]])
        await repository.refresh()
        #expect(repository.place == "acme/shop, on GitLab")
    }
}
