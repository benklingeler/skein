import Foundation
import Testing
@testable import TerminalPrototype

@Suite(.takesTurns)
struct GitSyncTests {
    @Test func aBranchIsPublishedPushedAndPulled() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        #expect(repository.state.step == .fetch)
        #expect(repository.pages?.start.absoluteString == "https://gitlab.com/acme/shop")
        #expect(repository.state.isOnDefaultBranch)

        #expect(await repository.createBranch("feature/lists").value)
        #expect(repository.state.step == .publish)
        try sandbox.write("four\n", to: "mine/more.txt")
        #expect(await repository.commitAndSync("More").value)
        #expect(repository.status.upstream == "origin/feature/lists")
        #expect(repository.state.step == .fetch)
        #expect(repository.notice?.text == "feature/lists is on GitLab")

        try sandbox.write("five\n", to: "mine/more.txt")
        #expect(await repository.commit("Again").value)
        #expect(repository.state.step == .push(1))
        #expect(await repository.unpushed().count == 1)
        #expect(await repository.sync()?.value == true)
        #expect(repository.notice?.text == "Pushed 1 commit")
        #expect(await repository.unpushed().isEmpty)
    }

    @Test func newCommitsAreFetchedAndPulled() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try await sandbox.otherPushes("one\n")
        try await sandbox.otherPushes("one\nfour\n")
        #expect(await repository.fetch().value)
        #expect(repository.notice?.text == "2 new commits on GitLab")
        #expect(repository.state.step == .pull(2))
        // Changes in another file do not get in the way.
        try sandbox.write("mine\n", to: "mine/mine.txt")
        #expect(await repository.sync()?.value == true)
        #expect(repository.notice?.text == "Pulled 2 commits")
        #expect(sandbox.text(of: "mine/list.txt") == "one\nfour\n")
        #expect(await repository.fetch().value)
        #expect(repository.notice?.text == "Nothing new on GitLab")
    }

    @Test(arguments: [AppSettings.PullStyle.rebase, .merge])
    func bothSidesComeTogether(style: AppSettings.PullStyle) async throws {
        let settings = AppSettings()
        settings.pullStyle = style
        let sandbox = try GitSandbox(settings: settings)
        let repository = try await sandbox.shop()
        try await sandbox.otherPushes("theirs\n", to: "theirs.txt")
        try sandbox.write("mine\n", to: "mine/mine.txt")
        #expect(await repository.commit("Mine").value)
        // This Mac does not know the other commit yet, so the push fails and both sides are brought together.
        #expect(repository.state.step == .push(1))
        #expect(await repository.sync()?.value == true)
        #expect(repository.state.step == .fetch)
        #expect(repository.notice?.text == "Pulled 1 and pushed \(style == .rebase ? "1 commit" : "2 commits")")
        let subjects = await repository.history().map(\.subject)
        #expect(subjects.count == (style == .rebase ? 3 : 4))
        #expect(subjects.contains("Theirs") && subjects.contains("Mine"))
    }

    @Test func theSettingOfGitCountsMore() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try await sandbox.git("config", "pull.rebase", "false", in: "mine")
        try await sandbox.otherPushes("theirs\n", to: "theirs.txt")
        try sandbox.write("mine\n", to: "mine/mine.txt")
        #expect(await repository.commit("Mine").value)
        #expect(await repository.sync()?.value == true)
        #expect(await repository.history().count == 4, "a merge has a commit of its own")

        // The one of the branch counts even more.
        try await sandbox.git("config", "branch.main.rebase", "true", in: "mine")
        try await sandbox.otherPushes("more\n", to: "theirs.txt")
        try sandbox.write("more\n", to: "mine/mine.txt")
        #expect(await repository.commit("More").value)
        #expect(await repository.sync()?.value == true)
        #expect(await repository.history(1).first?.parents.count == 1)
    }

    @Test func aMergeThatSomeoneMadeStays() async throws {
        let sandbox = try GitSandbox()
        #expect(sandbox.service.settings.pullStyle == .rebase)
        let repository = try await sandbox.shop()
        #expect(await repository.createBranch("topic").value)
        try sandbox.write("t\n", to: "mine/topic.txt")
        #expect(await repository.commit("Topic").value)
        let branches = await repository.branches()
        #expect(await repository.switchTo(try #require(branches.first { $0.name == "main" })).value)
        try sandbox.write("m\n", to: "mine/mine.txt")
        #expect(await repository.commit("Mine").value)
        #expect(await repository.merge(try #require(branches.first { $0.name == "topic" })).value)
        let merged = repository.status.commit
        try await sandbox.otherPushes("theirs\n", to: "theirs.txt")
        #expect(await repository.fetch().value)
        #expect(await repository.sync()?.value == true)
        let history = await repository.history()
        #expect(history.contains { $0.hash == merged } && history.first?.parents.count == 2)
    }

    /// Agents like to start with "git switch --create fix origin/main", and then git follows that branch.
    @Test func aBranchGoesToItsOwnName() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        let host = "hosts/gitlab.com/acme/shop.git"
        let before = try await sandbox.git("rev-parse", "main", in: host)
        try await sandbox.git("switch", "--quiet", "--create", "fix", "origin/main", in: "mine")
        try sandbox.write("x\n", to: "mine/x.txt")
        try await sandbox.commit("Fix", in: "mine")
        await repository.refresh()
        #expect(repository.status.upstream == nil && repository.state.step == .publish)
        let listed = try #require(await repository.branches().first { $0.name == "fix" })
        #expect(listed.upstream == nil && listed.ahead == 0)

        #expect(await repository.sync()?.value == true)
        #expect(repository.status.upstream == "origin/fix" && repository.state.step == .fetch)
        #expect(repository.notice?.text == "fix is on GitLab")
        #expect(try await sandbox.git("rev-parse", "main", in: host) == before)
        #expect(try await sandbox.git("config", "branch.fix.merge", in: "mine") == "refs/heads/fix")
    }

    @Test func aPushInTheTerminalIsNoticed() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        #expect(await repository.createBranch("fix").value)
        try sandbox.write("x\n", to: "mine/x.txt")
        #expect(await repository.commit("Fix").value)
        // Without "--set-upstream", git does not remember where the branch went.
        try await sandbox.git("push", "--quiet", "origin", "fix", in: "mine")
        await repository.refresh()
        #expect(repository.status.upstream == "origin/fix" && repository.state.step == .fetch)
        #expect(await repository.branches().first { $0.name == "fix" }?.upstream == "origin/fix")
        try sandbox.write("y\n", to: "mine/x.txt")
        #expect(await repository.commit("More").value)
        #expect(repository.state.step == .push(1))
        #expect(await repository.sync()?.value == true && repository.state.step == .fetch)
    }

    @Test func someoneCanWantToPushToAnotherName() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try await sandbox.git("config", "push.default", "upstream", in: "mine")
        try await sandbox.git("switch", "--quiet", "--create", "fix", "origin/main", in: "mine")
        try sandbox.write("x\n", to: "mine/x.txt")
        #expect(await repository.commit("Fix").value)
        #expect(repository.status.upstream == "origin/main" && repository.state.step == .push(1))
        #expect(await repository.sync()?.value == true)
        #expect(try await sandbox.git("rev-parse", "main", in: "hosts/gitlab.com/acme/shop.git") == repository.status.commit)
    }

    @Test func aBranchInTheWayIsForgottenInTheBackground() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try await sandbox.git("push", "--quiet", "origin", "main:feature", in: "other")
        #expect(await repository.fetch().value)
        try await sandbox.git("push", "--quiet", "origin", ":feature", "main:feature/header", in: "other")
        #expect(await repository.fetchQuietly() && repository.fetchFailure == nil)
        #expect(await repository.branches().map(\.name) == ["main", "origin/feature/header"])
    }

    @Test func changesInTheWayAreSetAside() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try await sandbox.otherPushes("one\ntwo\nthree\nfour\nfive\nsix\nseven\n")
        try sandbox.write("zero\none\ntwo\nthree\n", to: "mine/list.txt")
        #expect(await repository.fetch().value)
        #expect(await repository.sync()?.value == false)
        let trouble = try #require(repository.trouble)
        #expect(trouble.failure.reason == .changesInTheWay)
        #expect(trouble.title == "Your changes are in the way")
        #expect(sandbox.text(of: "mine/list.txt") == "zero\none\ntwo\nthree\n")
        try #require(trouble.remedies.first).act()
        // Everything waits for what was asked before.
        #expect(await repository.fetch().value)
        #expect(repository.trouble == nil)
        #expect(sandbox.text(of: "mine/list.txt") == "zero\none\ntwo\nthree\nfour\nfive\nsix\nseven\n")
        #expect(repository.status.stashes == 0)
        #expect(repository.state.step == .fetch)
    }

    @Test(arguments: [AppSettings.PullStyle.rebase, .merge])
    func changesInOtherFilesNeedNoQuestion(style: AppSettings.PullStyle) async throws {
        let sandbox = try GitSandbox()
        sandbox.service.settings.pullStyle = style
        let repository = try await sandbox.shop()
        try await sandbox.otherPushes("theirs\n", to: "theirs.txt")
        try sandbox.write("mine\n", to: "mine/mine.txt")
        #expect(await repository.commit("Mine").value)
        try sandbox.write("chosen\n", to: "mine/list.txt")
        try await sandbox.git("add", "list.txt", in: "mine")
        try sandbox.write("new\n", to: "mine/new.txt")
        await repository.refresh()
        let changes = repository.status.changes
        #expect(changes.map(\.kind) == [.modified, .untracked] && changes[0].unstaged == nil)
        #expect(await repository.sync()?.value == true)
        #expect(repository.status.changes == changes, "also what was chosen for the next commit")
        #expect(repository.status.stashes == 0 && repository.state.step == .fetch)
        #expect(sandbox.text(of: "mine/theirs.txt") == "theirs\n")
    }

    /// Goes on with the changes of the test above until there is a conflict between the commits.
    private func conflict(_ style: AppSettings.PullStyle, in sandbox: GitSandbox) async throws -> GitRepository {
        sandbox.service.settings.pullStyle = style
        let repository = try await sandbox.shop()
        try await sandbox.otherPushes("a\n", to: "a.txt")
        #expect(await repository.fetch().value)
        #expect(await repository.sync()?.value == true)
        try await sandbox.otherPushes("one\ntheirs\nthree\n")
        try sandbox.write("one\nmine\nthree\n", to: "mine/list.txt")
        #expect(await repository.commit("Mine").value)
        try sandbox.write("changed\n", to: "mine/a.txt")
        try await sandbox.git("add", "a.txt", in: "mine")
        try sandbox.write("new\n", to: "mine/new.txt")
        #expect(await repository.sync()?.value == false)
        #expect(repository.trouble?.failure.reason == .conflicts && repository.state.hasChangesAside)
        #expect(repository.status.conflicts.map(\.path) == ["list.txt"])
        #expect(sandbox.text(of: "mine/a.txt") == "a\n")
        return repository
    }

    @Test(arguments: [AppSettings.PullStyle.rebase, .merge])
    func otherChangesComeBackAfterAConflict(style: AppSettings.PullStyle) async throws {
        let sandbox = try GitSandbox()
        let repository = try await conflict(style, in: sandbox)
        let conflicts = repository.status.conflicts
        #expect(await repository.resolve(conflicts, with: .mine).value)
        #expect(await repository.resolve(conflicts, with: .theirs).value, "a second click finds nothing to resolve")
        #expect(await repository.continueOperation().value)
        #expect(repository.state.operation == nil && !repository.state.hasChangesAside && repository.trouble == nil)
        #expect(sandbox.text(of: "mine/list.txt") == "one\nmine\nthree\n")
        #expect(sandbox.text(of: "mine/a.txt") == "changed\n" && sandbox.text(of: "mine/new.txt") == "new\n")
        #expect(repository.status.changes.map(\.path) == ["a.txt", "new.txt"] && repository.status.stashes == 0)
    }

    @Test(arguments: [AppSettings.PullStyle.rebase, .merge])
    func otherChangesComeBackWithEverythingElse(style: AppSettings.PullStyle) async throws {
        let sandbox = try GitSandbox()
        let repository = try await conflict(style, in: sandbox)
        #expect(await repository.abortOperation().value)
        #expect(repository.state.operation == nil && repository.trouble == nil && repository.status.stashes == 0)
        #expect(sandbox.text(of: "mine/list.txt") == "one\nmine\nthree\n")
        #expect(sandbox.text(of: "mine/a.txt") == "changed\n" && sandbox.text(of: "mine/new.txt") == "new\n")
        #expect(repository.state.step == .sync(behind: 1, ahead: 1))
    }

    @Test func aStoppedPullBringsTheChangesBackToo() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try await sandbox.otherPushes("one\ntwo\nthree\nfour\nfive\nsix\n")
        try sandbox.write("zero\none\ntwo\nthree\n", to: "mine/list.txt")
        try sandbox.hook("post-merge", in: "mine/.git", "touch \"$HOME/merged\"\nsleep 1")
        #expect(await repository.fetch().value)
        let pull = repository.bringTogether(settingAside: true)
        try await sandbox.wait { FileManager.default.fileExists(atPath: sandbox.path("home/merged")) }
        repository.stop()
        #expect(await pull.value == false)
        #expect(sandbox.text(of: "mine/list.txt") == "zero\none\ntwo\nthree\nfour\nfive\nsix\n")
        #expect(repository.trouble == nil && repository.status.stashes == 0)
        #expect(repository.status.changes.map(\.path) == ["list.txt"])
    }

    @Test(arguments: [AppSettings.PullStyle.rebase, .merge])
    func changesThatNoLongerFitAreAConflict(style: AppSettings.PullStyle) async throws {
        let sandbox = try GitSandbox()
        sandbox.service.settings.pullStyle = style
        let repository = try await sandbox.shop()
        try await sandbox.otherPushes("one\ntheirs\nthree\n")
        try await sandbox.otherPushes("theirs\n", to: "new.txt")
        try sandbox.write("x\n", to: "mine/x.txt")
        #expect(await repository.commit("Mine").value)
        try sandbox.write("one\nmine\nthree\n", to: "mine/list.txt")
        try await sandbox.git("add", "list.txt", in: "mine")
        try sandbox.write("mine\n", to: "mine/new.txt")
        #expect(await repository.sync()?.value == false)
        #expect(repository.trouble?.failure.reason == .changesInTheWay)
        #expect(repository.trouble?.failure.said == "list.txt\nnew.txt")
        #expect(repository.trouble?.remedies.map(\.title) == ["Set Aside and Go On"])

        #expect(await repository.bringTogether(settingAside: true).value == false)
        let trouble = try #require(repository.trouble)
        #expect(trouble.failure.reason == .changesConflict && trouble.short == "Has conflicts")
        #expect(trouble.headline == "Your changes conflict with the files here" && trouble.remedies.isEmpty)
        #expect(repository.state.operation == nil && repository.status.stashes == 1, "a copy of them stays")
        let conflicts = repository.status.conflicts
        #expect(conflicts.map(\.path) == ["list.txt", "new.txt"])
        #expect(await repository.resolve([conflicts[0]], with: .mine).value)
        #expect(await repository.resolve([conflicts[1]], with: .theirs).value)
        #expect(sandbox.text(of: "mine/list.txt") == "one\nmine\nthree\n")
        #expect(sandbox.text(of: "mine/new.txt") == "theirs\n")
        #expect(repository.status.conflicts.isEmpty && repository.trouble == nil)
        #expect(repository.state.step == .push(style == .rebase ? 1 : 2))
    }

    @Test func theSameNewFileOnBothSidesIsNoConflict() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try await sandbox.otherPushes("same\n", to: "new.txt")
        try sandbox.write("same\n", to: "mine/new.txt")
        #expect(await repository.fetch().value)
        #expect(await repository.bringTogether(settingAside: true).value)
        #expect(repository.status.changes.isEmpty && repository.status.stashes == 0 && repository.state.step == .fetch)
    }

    @Test func marksAreFoundInOldFilesToo() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        let file = sandbox.folder.appending(path: "mine/old.txt")
        try Data([0x67, 0x72, 0xFC, 0x6E, 0x0A] + "<<<<<<< HEAD\na\n=======\nb\n>>>>>>> x\n".utf8).write(to: file)
        #expect(repository.firstMark(in: GitChange(path: "old.txt", unstaged: .conflict)) == 2)
    }

    @Test func conflictsAreResolvedOrTakenBack() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try await sandbox.otherPushes("one\ntheirs\nthree\n")
        try sandbox.write("one\nmine\nthree\n", to: "mine/list.txt")
        #expect(await repository.commit("Mine").value)
        #expect(await repository.sync()?.value == false)
        #expect(repository.trouble?.failure.reason == .conflicts)
        #expect(repository.state.operation == .rebase(step: 1, total: 1))
        #expect(repository.state.headName == "main", "also while git is on no branch")
        #expect(repository.state.step == GitState.Step.none)
        let conflict = try #require(repository.status.conflicts.first)
        #expect(repository.hasMarks(conflict) && repository.firstMark(in: conflict) == 2)
        let commit = repository.status.commit
        #expect(await repository.commit("Half").value == false, "the marks would be in the commit")
        #expect(repository.trouble?.failure.reason == .conflicts)
        _ = await repository.amend("Half").value
        #expect(repository.notice?.text == "Nothing was added, because git is in the middle of something else")
        #expect(repository.status.conflicts == [conflict] && repository.status.commit == commit)

        #expect(await repository.abortOperation().value)
        #expect(repository.state.operation == nil)
        #expect(repository.trouble == nil)
        #expect(sandbox.text(of: "mine/list.txt") == "one\nmine\nthree\n")

        #expect(await repository.sync()?.value == false)
        repository.resolve(repository.status.conflicts, with: .mine)
        #expect(await repository.continueOperation().value)
        #expect(repository.state.operation == nil)
        #expect(sandbox.text(of: "mine/list.txt") == "one\nmine\nthree\n", "mine is what I wrote, also in a rebase")
        #expect(repository.state.step == .push(1))
    }

    @Test func aConflictInAMergeKeepsTheOtherSide() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        #expect(await repository.createBranch("other").value)
        try sandbox.write("one\ntheirs\nthree\n", to: "mine/list.txt")
        try sandbox.write("x\n", to: "mine/gone.txt")
        #expect(await repository.commit("Theirs").value)
        let branches = await repository.branches()
        #expect(await repository.switchTo(try #require(branches.first { $0.name == "main" })).value)
        try sandbox.write("one\nmine\nthree\n", to: "mine/list.txt")
        #expect(await repository.commit("Mine").value)

        #expect(await repository.merge(try #require(branches.first { $0.name == "other" })).value == false)
        #expect(repository.state.operation == .merge)
        repository.resolve(repository.status.conflicts, with: .theirs)
        #expect(await repository.continueOperation().value)
        #expect(sandbox.text(of: "mine/list.txt") == "one\ntheirs\nthree\n")
        #expect(await repository.history(1).first?.parents.count == 2)
    }

    @Test func aFileThatOneSideDeletedIsAConflictToo() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try await sandbox.git("rm", "--quiet", "list.txt", in: "other")
        try await sandbox.git("commit", "--quiet", "--message", "Away with it", in: "other")
        try await sandbox.git("push", "--quiet", in: "other")
        try sandbox.write("one\nmine\nthree\n", to: "mine/list.txt")
        #expect(await repository.commit("Mine").value)
        #expect(await repository.sync()?.value == false)
        let conflict = try #require(repository.status.conflicts.first)
        #expect(conflict.isDeletedOnOneSide)
        #expect(!repository.isWrittenByHand(conflict), "without marks, but nobody decided anything")
        repository.resolve(repository.status.conflicts, with: .theirs)
        #expect(await repository.continueOperation().value)
        #expect(repository.state.operation == nil)
        #expect(sandbox.text(of: "mine/list.txt") == nil)
    }

    @Test func onlyATextCanBeResolvedByHand() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        let conflict = GitChange(path: "list.txt", unstaged: .conflict)
        #expect(repository.isWrittenByHand(conflict))
        try sandbox.write("<<<<<<< HEAD\na\n=======\nb\n>>>>>>> x\n", to: "mine/list.txt")
        #expect(!repository.isWrittenByHand(conflict))
        try Data([1, 0, 2]).write(to: sandbox.folder.appending(path: "mine/list.txt"))
        #expect(!repository.isWrittenByHand(conflict), "git puts no marks into a picture")
    }

    @Test func aProtectedBranchSendsTheCommitsToANewOne() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try sandbox.hook("pre-receive", in: "hosts/gitlab.com/acme/shop.git", """
        while read old new name; do
            test "$name" = refs/heads/main || continue
            echo "GitLab: You are not allowed to push code to protected branches on this project."
            exit 1
        done
        """)
        try sandbox.write("mine\n", to: "mine/mine.txt")
        #expect(await repository.commit("Mine").value)
        #expect(await repository.sync()?.value == false)
        let trouble = try #require(repository.trouble)
        #expect(trouble.failure.reason == .protected)
        var asked: GitRepository?
        sandbox.service.onNewBranch = { asked = $0 }
        try #require(trouble.remedies.first).act()
        #expect(asked === repository)

        #expect(await repository.moveCommits(to: "mine").value)
        #expect(repository.status.branch == "mine")
        #expect(repository.status.upstream == "origin/mine")
        #expect(try await sandbox.git("rev-parse", "main", in: "mine") == sandbox.git("rev-parse", "origin/main", in: "mine"))
    }

    @Test func aChangedCommitReplacesTheOneOnTheHost() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        #expect(await repository.createBranch("feature").value)
        try sandbox.write("1\n", to: "mine/a.txt")
        #expect(await repository.commitAndSync("One").value)
        try sandbox.write("2\n", to: "mine/a.txt")
        // Skein itself changes no commit that is on the host.
        try await sandbox.git("commit", "--quiet", "--all", "--amend", "--message", "Two", in: "mine")
        await repository.refresh()
        #expect(repository.state.step == .sync(behind: 1, ahead: 1))
        #expect(await repository.replaceRemote().value)
        #expect(repository.state.step == .fetch)
        #expect(await repository.history().map(\.subject) == ["Two", "First"])
    }

    @Test func aStoppedCommandLeavesNoTrouble() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try sandbox.hook("pre-push", in: "mine/.git", "sleep 20")
        try sandbox.write("mine\n", to: "mine/mine.txt")
        #expect(await repository.commit("Mine").value)
        let push = try #require(repository.sync())
        try await Task.sleep(for: .milliseconds(400))
        #expect(repository.activity == .pushing)
        try sandbox.write("next\n", to: "mine/next.txt")
        let tick = repository.include([GitChange(path: "next.txt", unstaged: .untracked)], true)
        let start = Date.now
        repository.stop()
        #expect(await push.value == false)
        #expect(-start.timeIntervalSinceNow < 5)
        #expect(repository.trouble == nil && repository.activity == nil)
        #expect(repository.state.step == .push(1))
        #expect(await tick.value && repository.status.staged.map(\.path) == ["next.txt"], "only the push was stopped")
    }

    @Test func theBackgroundGivesUpAfterAFailure() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try await sandbox.otherPushes("one\n")
        await repository.fetchQuietly()
        #expect(repository.state.step == .pull(1))
        #expect(repository.notice == nil)

        try FileManager.default.moveItem(
            at: sandbox.folder.appending(path: "hosts"), to: sandbox.folder.appending(path: "away")
        )
        await repository.fetchQuietly()
        #expect(repository.fetchFailure != nil)
        #expect(repository.trouble == nil, "nobody asked for it")
        #expect(await repository.fetch().value == false)
        #expect(repository.trouble?.failure.reason == .notThere)
        try FileManager.default.moveItem(
            at: sandbox.folder.appending(path: "away"), to: sandbox.folder.appending(path: "hosts")
        )
        #expect(await repository.fetch().value)
        #expect(repository.fetchFailure == nil && repository.trouble == nil)
    }

    @Test func aLostConnectionIsTriedAgain() async throws {
        let sandbox = try GitSandbox(tools: ["ssh": "echo 'ssh: connect to host x port 22: Network is unreachable' >&2; exit 255"])
        let repository = try await sandbox.shop()
        try await sandbox.otherPushes("one\n")
        try await sandbox.git("remote", "set-url", "origin", "git@away.example:acme/shop.git", in: "mine")
        await repository.refresh()
        #expect(repository.needsFetch(after: 0))
        #expect(await repository.fetchQuietly() == false)
        #expect(repository.fetchFailure?.reason == .noConnection && repository.trouble == nil)
        #expect(!repository.needsFetch(after: 0), "the next try waits a minute")

        try await sandbox.git("remote", "set-url", "origin", "git@gitlab.com:acme/shop.git", in: "mine")
        await repository.refresh()
        #expect(await repository.fetchQuietly())
        #expect(repository.fetchFailure == nil && repository.state.step == .pull(1))
        #expect(!repository.needsFetch(after: 60))
    }

    @Test func theUserDoesNotWaitForTheBackground() async throws {
        // Only the first one that asks the host has to wait.
        let sandbox = try GitSandbox(tools: ["upload": "mkdir \"$HOME/asked\" 2>/dev/null && sleep 20\nexec git upload-pack \"$@\""])
        let repository = try await sandbox.shop()
        try await sandbox.otherPushes("one\n")
        try await sandbox.git("config", "remote.origin.uploadpack", sandbox.path("bin/upload"), in: "mine")
        let background = Task { await repository.fetchQuietly() }
        try await sandbox.wait { FileManager.default.fileExists(atPath: sandbox.path("home/asked")) }
        let start = ContinuousClock.now
        #expect(await repository.fetch().value)
        #expect(ContinuousClock.now - start < .seconds(15))
        #expect(repository.state.step == .pull(1))
        #expect(await background.value == false && repository.fetchFailure == nil, "it was only in the way")
    }

    @Test func anOlderLookDoesNotReplaceANewerOne() async throws {
        // While the folder "slow" is there, the next look takes a second to tell what it saw.
        let git: URL = try #require(GitProgram.find(in: "/opt/homebrew/bin:/usr/bin"))
        let sandbox = try GitSandbox(tools: ["git": """
        case "$*" in *status*) if rmdir "$HOME/slow" 2>/dev/null; then
            \(git.path) "$@" > "$HOME/seen"
            touch "$HOME/done"
            sleep 1
            exec cat "$HOME/seen"
        fi;; esac
        exec \(git.path) "$@"
        """])
        let repository = try await sandbox.shop()
        try FileManager.default.createDirectory(atPath: sandbox.path("home/slow"), withIntermediateDirectories: true)
        let old = Task { await repository.refresh() }
        try await sandbox.wait { FileManager.default.fileExists(atPath: sandbox.path("home/done")) }
        try sandbox.write("x\n", to: "mine/x.txt")
        await repository.refresh()
        #expect(repository.status.changes.map(\.path) == ["x.txt"])
        await old.value
        #expect(repository.status.changes.map(\.path) == ["x.txt"])
    }
}

@Suite(.takesTurns)
struct GitBranchTests {
    @Test func branchesAreListedOnce() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try await sandbox.git("switch", "--quiet", "--create", "theirs", in: "other")
        try sandbox.write("x\n", to: "other/x.txt")
        try await sandbox.commit("Work", in: "other")
        try await sandbox.git("push", "--quiet", "--set-upstream", "origin", "theirs", in: "other")
        #expect(await repository.fetch().value)
        #expect(await repository.createBranch("mine").value)
        let branches = await repository.branches()
        #expect(Set(branches.map(\.name)) == ["main", "mine", "origin/theirs"])
        #expect(branches.filter(\.isCurrent).map(\.name) == ["mine"])

        #expect(await repository.switchTo(try #require(branches.first { $0.isRemote })).value)
        #expect(repository.status.branch == "theirs")
        #expect(repository.status.upstream == "origin/theirs")
        #expect(repository.notice?.text == "On theirs")
        #expect(await repository.branches().filter(\.isRemote).isEmpty)
    }

    @Test func changesComeAlongOrStay() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        #expect(await repository.createBranch("longer").value)
        try sandbox.write("one\ntwo\nthree\nfour\nfive\nsix\n", to: "mine/list.txt")
        #expect(await repository.commit("Longer").value)
        try sandbox.write("zero\none\ntwo\nthree\nfour\nfive\nsix\n", to: "mine/list.txt")
        let main = try #require(await repository.branches().first { $0.name == "main" })
        #expect(await repository.switchTo(main).value == false)
        #expect(repository.trouble?.remedies.map(\.title) == ["Take Them Along", "Set Aside"])
        #expect(await repository.switchTo(main, .leave).value)
        #expect(repository.status.changes.isEmpty)
        #expect(await repository.stashes().map(\.title) == ["Work on longer"])
        #expect(sandbox.text(of: "mine/list.txt") == "one\ntwo\nthree\n")

        try sandbox.write("zero\none\ntwo\nthree\n", to: "mine/list.txt")
        let longer = try #require(await repository.branches().first { $0.name == "longer" })
        #expect(await repository.switchTo(longer, .bring).value)
        #expect(sandbox.text(of: "mine/list.txt") == "zero\none\ntwo\nthree\nfour\nfive\nsix\n")
        #expect(repository.status.stashes == 1, "only the one from before")
    }

    @Test func aDeletedBranchComesBack() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        #expect(await repository.createBranch("try").value)
        try sandbox.write("x\n", to: "mine/x.txt")
        #expect(await repository.commit("Try").value)
        let branches = await repository.branches()
        #expect(await repository.switchTo(try #require(branches.first { $0.name == "main" })).value)
        let tried = try #require(branches.first { $0.name == "try" })
        #expect(await repository.delete([tried]).value == false)
        #expect(repository.trouble?.failure.reason == .unmerged)
        #expect(await repository.delete([tried], evenUnmerged: true).value)
        #expect(await repository.branches().map(\.name) == ["main"])
        let undo = try #require(repository.notice?.action)
        undo.act()
        #expect(await repository.rename(tried, to: "tried").value)
        #expect(await Set(repository.branches().map(\.name)) == ["main", "tried"])
    }

    @Test func onlyTheBranchThatTheUserSawIsDeleted() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        #expect(await repository.createBranch("try").value)
        try sandbox.write("x\n", to: "mine/x.txt")
        #expect(await repository.commitAndSync("Try").value)
        let seen = await repository.branches()
        let (main, old) = (try #require(seen.first { $0.name == "main" }), try #require(seen.first { $0.name == "try" }))
        #expect(await repository.switchTo(main).value)

        // An agent goes on there while the user reads the question.
        try await sandbox.git("worktree", "add", "--quiet", sandbox.path("agent"), "try", in: "mine")
        #expect(await repository.switchTo(old).value == false)
        #expect(repository.trouble?.failure.reason == .usedElsewhere)
        try sandbox.write("y\n", to: "agent/y.txt")
        try await sandbox.commit("Agent", in: "agent")
        try await sandbox.git("worktree", "remove", sandbox.path("agent"), in: "mine")
        #expect(await repository.delete([old], evenUnmerged: true).value == false)
        #expect(repository.trouble?.failure.reason == .newCommits)

        let new = try #require(await repository.branches().first { $0.name == "try" })
        #expect(new.subject == "Agent" && new.ahead == 1)
        #expect(await repository.delete([new], evenUnmerged: true).value)
        try #require(repository.notice?.action).act()
        try await sandbox.wait { repository.notice?.text == "try is back" && !repository.isBusy }
        #expect(await repository.branches().first { $0.name == "try" } == new, "it follows its other side again")
    }

    @Test func commitsOnNoBranchAreNotForgotten() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try await sandbox.git("switch", "--quiet", "--detach", in: "mine")
        await repository.refresh()
        let main = try #require(await repository.branches().first { $0.name == "main" })
        #expect(await repository.switchTo(main).value, "nothing gets lost")

        try await sandbox.git("switch", "--quiet", "--detach", in: "mine")
        try sandbox.write("x\n", to: "mine/x.txt")
        #expect(await repository.commit("Loose").value)
        let loose = try #require(repository.status.commit)
        #expect(await repository.switchTo(main).value == false)
        let trouble = try #require(repository.trouble)
        #expect(trouble.failure.reason == .looseCommits(1) && trouble.title == "1 commit is on no branch")
        #expect(trouble.remedies.map(\.title) == ["New Branch…", "Leave Them"])
        #expect(await repository.createBranch("other", from: "main").value == false, "that would lose it too")
        #expect(repository.status.commit == loose && repository.status.branch == nil)

        #expect(await repository.createBranch("saved").value)
        #expect(await repository.switchTo(main).value)
        try await sandbox.git("switch", "--quiet", "--detach", "saved", in: "mine")
        try await sandbox.git("branch", "--quiet", "-D", "saved", in: "mine")
        #expect(await repository.switchTo(main).value == false)
        try #require(repository.trouble?.remedies.last).act()
        try await sandbox.wait { repository.status.branch == "main" && !repository.isBusy }
        #expect(repository.trouble == nil)
    }

    @Test func aNewBranchCanStartElsewhere() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        let start = try #require(repository.status.commit)
        try sandbox.write("one\ntwo\nthree\nfour\n", to: "mine/list.txt")
        #expect(await repository.commit("Longer").value)
        try sandbox.write("zero\none\ntwo\nthree\nfour\n", to: "mine/list.txt")
        #expect(await repository.createBranch("fix", from: start).value == false)
        #expect(repository.trouble?.remedies.map(\.title) == ["Take Them Along", "Set Aside"])
        #expect(await repository.createBranch("fix", from: start, .leave).value)
        #expect(repository.notice?.text == "On the new branch fix, your changes are set aside")
        #expect(repository.status.branch == "fix" && repository.status.commit == start)
        #expect(await repository.stashes().map(\.title) == ["Work on main"])

        #expect(await repository.createBranch("fix/more").value == false)
        #expect(repository.trouble?.failure.reason == .nameInTheWay)
        #expect(await repository.createBranch("away", from: "origin/main").value)
        #expect(repository.state.config["branch.away.merge"] == nil, "it is another branch")
        #expect(repository.state.step == .publish)
    }

    @Test func changesAreBackWhenASwitchFails() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try sandbox.write("changed\n", to: "mine/list.txt")
        try sandbox.write("new\n", to: "mine/new.txt")
        try await sandbox.git("add", "list.txt", in: "mine")
        await repository.refresh()
        let changes = repository.status.changes
        let gone = GitBranch(reference: "refs/heads/gone")
        for luggage in [GitRepository.Luggage.bring, .leave] {
            #expect(await repository.switchTo(gone, luggage).value == false)
            #expect(repository.status.changes == changes && repository.status.stashes == 0)
        }
    }

    @Test func aMergedBranchIsFinished() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        #expect(await repository.createBranch("feature").value)
        try sandbox.write("x\n", to: "mine/x.txt")
        #expect(await repository.commitAndSync("Feature").value)
        // The host merges it into one new commit and deletes the branch.
        try await sandbox.otherPushes("x\n", to: "x.txt", message: "Feature (!1)")
        try await sandbox.git("push", "--quiet", "origin", "--delete", "feature", in: "other")
        #expect(await repository.fetch().value)
        #expect(repository.status.isUpstreamGone)
        #expect(repository.state.step == .finish)
        let before = repository.status
        #expect(await repository.finishBranch().value)
        #expect(repository.status.branch == "main")
        #expect(repository.state.step == .fetch)
        #expect(await repository.branches().map(\.name) == ["main"])
        #expect(sandbox.text(of: "mine/x.txt") == "x\n")

        try #require(repository.notice?.action).act()
        try await sandbox.wait { repository.notice?.text == "feature is back" && !repository.isBusy }
        let back = try #require(await repository.branches().first { $0.name == "feature" })
        #expect(back.commit == before.commit && back.upstream == "origin/feature" && back.isUpstreamGone)

        // An agent goes on with it while the user reads what the button does.
        #expect(await repository.switchTo(back).value)
        try sandbox.write("y\n", to: "mine/y.txt")
        try await sandbox.commit("Agent", in: "mine")
        #expect(await repository.finishBranch().value == false)
        #expect(repository.trouble?.failure.reason == .newCommits && repository.status.branch == "feature")
    }

    @Test func aBranchIsFinishedBesideOtherWork() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        #expect(await repository.createBranch("feature").value)
        try sandbox.write("one\ntwo\nthree\nfour\nfive\nsix\n", to: "mine/list.txt")
        #expect(await repository.commitAndSync("Feature").value)
        try await sandbox.otherPushes("one\ntwo\nthree\nfour\nfive\nsix\n", message: "Feature (!1)")
        try await sandbox.git("push", "--quiet", "origin", "--delete", "feature", in: "other")
        #expect(await repository.fetch().value)
        try sandbox.write("zero\none\ntwo\nthree\nfour\nfive\nsix\n", to: "mine/list.txt")
        try sandbox.write("new\n", to: "mine/new.txt")
        #expect(await repository.finishBranch().value == false)
        #expect(repository.trouble?.failure.reason == .changesInTheWay && repository.status.branch == "feature")
        try #require(repository.trouble?.remedies.first).act()
        try await sandbox.wait { repository.status.branch == "main" && !repository.isBusy }
        #expect(repository.trouble == nil && repository.status.stashes == 0 && repository.state.step == .fetch)
        #expect(sandbox.text(of: "mine/list.txt") == "zero\none\ntwo\nthree\nfour\nfive\nsix\n")
        #expect(sandbox.text(of: "mine/new.txt") == "new\n")
    }

    @Test func namesAreMadeToFitWhileTyping() {
        #expect(GitBranch.name(from: "Fix the login") == "Fix-the-login")
        #expect(GitBranch.name(from: "feature/new  thing ") == "feature/new-thing-")
        #expect(GitBranch.name(from: "a..b~c^d:e?f*g[h]") == "a.bcdefgh")
        #expect(GitBranch.name(from: "/a//b/") == "a/b")
        #expect(GitBranch.name(from: "-a/.b/c.lock") == "a/b/c")
        #expect(GitBranch.name(from: "@") == "")
        #expect(GitBranch.name(from: "ü/日本") == "ü/日本")
    }
}
