import Foundation
import Testing
@testable import TerminalPrototype

@Suite(.takesTurns)
struct GitCommitTests {
    @Test func aNewRepositoryGetsItsFirstCommit() async throws {
        let sandbox = try GitSandbox()
        try sandbox.write("hello\n", to: "new/README.md")
        try sandbox.write("a\n", to: "new/src/a file.txt")
        try sandbox.write("b\n", to: "new/src/deep/b.txt")
        try await sandbox.git("init", "--quiet", in: "new")
        let repository = try await sandbox.repository("new")
        #expect(repository.status.branch == "main")
        #expect(repository.status.commit == nil)
        #expect(repository.status.changes.map(\.path) == ["README.md", "src/a file.txt", "src/deep/b.txt"])
        #expect(repository.state.step == .create)

        repository.include([repository.status.changes[0]], true)
        #expect(await repository.commit("Start\n\n# not a comment").value)
        #expect(repository.status.changes.map(\.path) == ["src/a file.txt", "src/deep/b.txt"], "only what was chosen")
        #expect(repository.notice?.text == "Committed 1 file")
        #expect(try await sandbox.git("log", "--format=%B", in: "new").contains("# not a comment"))

        #expect(await repository.commit("Rest").value)
        #expect(repository.status.changes.isEmpty, "with nothing chosen, it takes all")
        let history = await repository.history()
        #expect(history.map(\.subject) == ["Rest", "Start"])
        #expect(history[1].body == "# not a comment")
        #expect(history[0].author == GitIdentity(name: "Ada Example", email: "ada@example.com"))
        #expect(await repository.files(in: history[1]).map(\.path) == ["README.md"])
        #expect(await repository.unpushed().isEmpty, "without a remote, nothing waits to be pushed")
    }

    @Test func filesAreChosenAndLeftOut() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try await sandbox.git("mv", "list.txt", "names.txt", in: "mine")
        try sandbox.write("new\n", to: "mine/[a] *.txt")
        try sandbox.write("other\n", to: "mine/a.txt")
        await repository.refresh()
        let renamed = try #require(repository.status.changes.first { $0.kind == .renamed })
        #expect(renamed.oldPath == "list.txt")

        repository.include([renamed], false)
        // A name with the signs of a pattern means only this file.
        let odd = try #require(repository.status.changes.first { $0.path == "[a] *.txt" })
        repository.include([odd], true)
        #expect(await repository.commit("Odd name").value)
        let last = try #require(await repository.history(1).first)
        #expect(await repository.files(in: last).map(\.path) == ["[a] *.txt"])
        #expect(Set(repository.status.changes.map(\.kind)) == [.deleted, .untracked])
    }

    @Test func leavingOutWorksBeforeTheFirstCommit() async throws {
        let sandbox = try GitSandbox()
        try sandbox.write("a\n", to: "new/a.txt")
        try await sandbox.git("init", "--quiet", in: "new")
        try await sandbox.git("add", "--all", in: "new")
        let repository = try await sandbox.repository("new")
        #expect(await repository.include(repository.status.changes, false).value)
        #expect(repository.status.changes == [GitChange(path: "a.txt", unstaged: .untracked)])
        #expect(sandbox.text(of: "new/a.txt") == "a\n")
    }

    @Test func theLastCommitIsUndoneAndAddedTo() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try sandbox.write("one\n", to: "mine/list.txt")
        #expect(await repository.commit("Shorter").value)
        #expect(await repository.undoCommit().value)
        #expect(repository.status.staged.map(\.path) == ["list.txt"])
        #expect(await repository.history().map(\.subject) == ["First"])

        #expect(await repository.commit("Shorter").value)
        try sandbox.write("more\n", to: "mine/more.txt")
        #expect(await repository.amend("").value)
        var last = try #require(await repository.history().first)
        #expect(last.subject == "Shorter")
        #expect(await repository.files(in: last).map(\.path) == ["list.txt", "more.txt"])
        #expect(await repository.amend("Shorter list").value, "a new message is enough")
        last = try #require(await repository.history().first)
        #expect(last.subject == "Shorter list")

        #expect(await repository.revert(last).value)
        #expect(sandbox.text(of: "mine/list.txt") == "one\ntwo\nthree\n")
        #expect(await repository.history().count == 3)
    }

    @Test func aCommitCanBeTakenBackAtOnce() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try sandbox.write("one\n", to: "mine/list.txt")
        repository.draft = "Shorter"
        #expect(await repository.commit("Shorter").value)
        #expect(repository.draft.isEmpty)
        var undo = try #require(repository.notice?.action)
        undo.act()
        #expect(repository.activity == .undoing, "from the click on")
        undo.act()
        try await sandbox.wait { repository.status.staged.count == 1 && !repository.isBusy }
        #expect(repository.draft == "Shorter", "the message comes back too")
        #expect(await repository.history().map(\.subject) == ["First"], "a double click takes back one commit")

        // The button can still be there when someone goes on in the terminal.
        #expect(await repository.commit("Shorter").value)
        undo = try #require(repository.notice?.action)
        repository.run(.fetching) { _ in
            #expect(repository.notice == nil, "it was about something else")
            return nil
        }
        try sandbox.write("x\n", to: "mine/x.txt")
        try await sandbox.commit("Later", in: "mine")
        undo.act()
        let text = "Nothing was undone, because the commit is not the last one any more"
        try await sandbox.wait { repository.notice?.text == text }
        #expect(await repository.history().map(\.subject) == ["Later", "Shorter", "First"])
    }

    @Test func onlyTheCommitThatTheUserSawIsChanged() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try sandbox.write("x\n", to: "mine/x.txt")
        #expect(await repository.commit("Mine").value)
        // An agent commits while the user looks at the menu.
        try sandbox.write("y\n", to: "mine/y.txt")
        try await sandbox.commit("Agent", in: "mine")
        try sandbox.write("z\n", to: "mine/z.txt")
        repository.draft = "Better words"
        #expect(await repository.amend("Better words").value)
        #expect(repository.notice?.text == "Nothing was added, because the commit is not the last one any more")
        #expect(repository.draft == "Better words" && repository.status.changes.map(\.path) == ["z.txt"])
        #expect(await repository.history().map(\.subject) == ["Agent", "Mine", "First"])

        // Or it pushes the commit.
        let seen = try #require(repository.status.commit)
        try await sandbox.git("push", "--quiet", in: "mine")
        #expect(await repository.undoCommit(seen).value)
        #expect(repository.notice?.text == "Nothing was undone, because the commit is on GitLab by now")
        #expect(await repository.history().count == 3)
    }

    @Test func wordsForTheNextCommitStay() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try sandbox.write("x\n", to: "mine/x.txt")
        repository.draft = " First words \n"
        let commit = repository.commit("First words")
        #expect(await commit.value)
        #expect(repository.draft.isEmpty)

        try sandbox.write("y\n", to: "mine/y.txt")
        repository.draft = "Second words"
        let next = repository.commit("Second words")
        repository.draft = "Third"
        #expect(await next.value)
        #expect(repository.draft == "Third", "someone began it while git was busy")
    }

    @Test func aCommitTakesOnlyWhatTheUserSaw() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try sandbox.write("seen\n", to: "mine/seen.txt")
        await repository.refresh()
        let seen = repository.status.changes
        // An agent writes a file while the user presses the button.
        try sandbox.write("later\n", to: "mine/later.txt")
        #expect(await repository.commit("Seen", files: seen).value)
        #expect(repository.status.changes.map(\.path) == ["later.txt"])
        #expect(await repository.amend("", files: []).value)
        #expect(repository.status.changes.map(\.path) == ["later.txt"])

        // Another one even puts everything into the next commit.
        try sandbox.write("one\n", to: "mine/list.txt")
        await repository.refresh()
        let list = repository.status.changes.filter { $0.path == "list.txt" }
        try await sandbox.git("add", "--all", in: "mine")
        #expect(await repository.commit("List", files: list).value)
        #expect(repository.status.changes == [GitChange(path: "later.txt", unstaged: .untracked)])
        #expect(repository.notice?.text == "Committed 1 file")
    }

    @Test func aFolderWithManyFilesIsOneEntry() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        for number in 0 ... 400 { try sandbox.write("x\n", to: "mine/new/\(number).txt") }
        await repository.refresh()
        #expect(repository.status.changes == [GitChange(path: "new/", unstaged: .untracked)])
        let seen = repository.status.changes
        repository.include(seen, true)
        #expect(await repository.commit("Many", files: seen).value)
        #expect(repository.status.changes.isEmpty && repository.notice?.text == "Committed 401 files")
    }

    @Test func onlyWhatIsNotPushedCanBeChanged() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        #expect(!repository.state.canChangeLastCommit, "it is on the host")
        try sandbox.write("x\n", to: "mine/x.txt")
        #expect(await repository.commit("Mine").value)
        #expect(repository.state.canChangeLastCommit)
        #expect(await repository.sync()?.value == true)
        #expect(!repository.state.canChangeLastCommit)
        #expect(await repository.createBranch("new").value)
        #expect(!repository.state.canChangeLastCommit, "the default branch has it")
        try sandbox.write("y\n", to: "mine/y.txt")
        #expect(await repository.commit("New").value)
        #expect(repository.state.canChangeLastCommit)
    }

    @Test func aNewFileWithTheOldNameWasNotSeen() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try await sandbox.git("mv", "list.txt", "names.txt", in: "mine")
        await repository.refresh()
        let seen = repository.status.changes
        #expect(seen.map(\.kind) == [.renamed])
        try sandbox.write("secret\n", to: "mine/list.txt")
        #expect(await repository.commit("Rename", files: seen).value)
        #expect(repository.status.changes == [GitChange(path: "list.txt", unstaged: .untracked)])

        // Git tells the same rename as two changes once nothing is chosen any more.
        try await sandbox.git("mv", "names.txt", "people.txt", in: "mine")
        await repository.refresh()
        let both = repository.status.changes.filter { $0.kind == .renamed }
        try await sandbox.git("reset", "--quiet", in: "mine")
        #expect(await repository.commit("Again", files: both).value)
        #expect(repository.status.changes.map(\.path) == ["list.txt"])
        #expect(try await sandbox.git("ls-files", in: "mine") == "people.txt")
    }

    @Test func aFileThatIsGoneKeepsNoOtherOut() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try sandbox.write("a\n", to: "mine/a.txt")
        try sandbox.write("b\n", to: "mine/b.txt")
        await repository.refresh()
        let seen = repository.status.changes
        try FileManager.default.removeItem(atPath: sandbox.path("mine/b.txt"))
        #expect(await repository.include(seen, true).value)
        #expect(repository.trouble == nil && repository.status.staged.map(\.path) == ["a.txt"])
    }

    @Test func aFileThatGitShallForgetIsOneChange() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try await sandbox.git("rm", "--quiet", "--cached", "list.txt", in: "mine")
        await repository.refresh()
        #expect(repository.status.changes == [GitChange(path: "list.txt", staged: .deleted)])
        #expect(await repository.discard(repository.status.changes).value)
        #expect(repository.status.changes.isEmpty && sandbox.text(of: "mine/list.txt") == "one\ntwo\nthree\n")
    }

    @Test func beforeTheFirstCommitAFileCanChangeAgain() async throws {
        let sandbox = try GitSandbox()
        try sandbox.write("a\n", to: "new/a.txt")
        try await sandbox.git("init", "--quiet", in: "new")
        try await sandbox.git("add", "--all", in: "new")
        try sandbox.write("b\n", to: "new/a.txt")
        let repository = try await sandbox.repository("new")
        #expect(await repository.include(repository.status.changes, false).value)
        #expect(repository.status.changes == [GitChange(path: "a.txt", unstaged: .untracked)])
        #expect(sandbox.text(of: "new/a.txt") == "b\n")
    }

    /// Of a submodule, a commit keeps only where it stands. Agents make folders for their branches in the repository.
    @Test func repositoriesInsideAreLeftAlone() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try await sandbox.host("acme/part")
        try await sandbox.git(
            "-c", "protocol.file.allow=always", "submodule", "--quiet", "add", "git@gitlab.com:acme/part.git", "part", in: "mine"
        )
        try await sandbox.commit("Part", in: "mine")
        try sandbox.write("changed\n", to: "mine/part/list.txt")
        try await sandbox.git("worktree", "add", "--quiet", "-b", "fix", ".agent/worktrees/fix", in: "mine")
        await repository.refresh()
        #expect(repository.status.changes.isEmpty, "nothing that a commit here could take")

        try sandbox.write("{}\n", to: "mine/.agent/settings.json")
        try await sandbox.commit("Inside", in: "mine/part")
        await repository.refresh()
        let changes = repository.status.changes
        #expect(changes.map(\.path) == [".agent/settings.json", "part"])
        #expect(changes.map(\.isSubmodule) == [false, true])
        #expect(await repository.discard([changes[1]]).value)
        #expect(repository.notice?.text == "There was nothing to discard any more")
        #expect(repository.status.changes == changes && sandbox.text(of: "mine/part/list.txt") == "changed\n")
        #expect(await repository.commit("Newer part", files: [changes[1]]).value)
        #expect(repository.status.changes.map(\.path) == [".agent/settings.json"])
    }

    @Test func filesAreLeftAloneFromNowOn() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try sandbox.write("a\n", to: "mine/logs/a.log")
        try sandbox.write("b\n", to: "mine/b [1].log")
        await repository.refresh()
        #expect(await repository.ignore(repository.status.changes).value)
        #expect(repository.status.changes.map(\.path) == [".gitignore"])
        #expect(sandbox.text(of: "mine/.gitignore") == "/b \\[1\\].log\n/logs/a.log\n")
        #expect(GitIgnore.adding(["/x", "/a"], to: "/a") == "/a\n/x\n", "known lines are not repeated")
        #expect(GitIgnore.pattern(for: "end ") == "/end\\ ")
    }

    @Test func anIgnoredFileIsNotInTheNextCommit() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try await sandbox.git("init", "--quiet", sandbox.path("new"), in: "")
        for (place, repository) in [("mine", repository), ("new", try await sandbox.repository("new"))] {
            try sandbox.write("KEY=1\n", to: "\(place)/.env")
            try await sandbox.git("add", ".env", in: place)
            await repository.refresh()
            #expect(await repository.ignore(repository.status.changes).value)
            #expect(repository.status.changes == [GitChange(path: ".gitignore", unstaged: .untracked)])
            #expect(sandbox.text(of: "\(place)/.env") == "KEY=1\n")
        }
    }

    @Test(arguments: [
        ".env", "api/.env.local", "prod.env", "keys/server.pem", "id_ed25519", "credentials.json", "my-service-account.json",
    ])
    func secretsAreKnownByTheirNames(file: String) {
        #expect(GitIgnore.mayHoldSecrets(file))
    }

    @Test(arguments: [".env.example", "environment.ts", "id_ed25519.pub", "keyboard.swift", "account.json"])
    func otherFilesAreNoSecrets(file: String) {
        #expect(!GitIgnore.mayHoldSecrets(file))
    }

    @Test func undoingTheFirstCommitKeepsTheFiles() async throws {
        let sandbox = try GitSandbox()
        try sandbox.write("a\n", to: "new/a.txt")
        try await sandbox.git("init", "--quiet", in: "new")
        let repository = try await sandbox.repository("new")
        #expect(await repository.commit("Start").value)
        #expect(await repository.undoCommit().value)
        #expect(repository.status.commit == nil)
        #expect(repository.status.staged.map(\.path) == ["a.txt"])
    }

    @Test func aCommitNeedsAName() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try await sandbox.git("config", "--global", "user.useConfigOnly", "true", in: "mine")
        try await sandbox.git("config", "--global", "--unset", "user.email", in: "mine")
        try sandbox.write("x\n", to: "mine/list.txt")
        await repository.refresh()
        #expect(!repository.state.config.identity.isComplete)
        #expect(await repository.commit("x").value == false)
        #expect(repository.trouble?.failure.reason == .noIdentity)

        #expect(await repository.setIdentity(GitIdentity(name: "Ada", email: "ada@shop.example")).value)
        #expect(await repository.commit("x").value)
        #expect(repository.trouble == nil)
        #expect(await repository.history(1).first?.author.email == "ada@shop.example")
    }

    @Test func anotherGitCanBeAtWork() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try sandbox.write("x\n", to: "mine/list.txt")
        let lock = sandbox.folder.appending(path: "mine/.git/index.lock")
        try Data().write(to: lock)
        let commit = repository.commit("x")
        try await Task.sleep(for: .milliseconds(500))
        try FileManager.default.removeItem(at: lock)
        #expect(await commit.value)
    }

    @Test func discardedFilesGoToTheTrash() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try sandbox.write("changed\n", to: "mine/list.txt")
        try sandbox.write("new\n", to: "mine/new.txt")
        try sandbox.write("chosen\n", to: "mine/chosen.txt")
        try await sandbox.git("add", "chosen.txt", in: "mine")
        await repository.refresh()
        #expect(await repository.discard(repository.status.changes).value)
        #expect(repository.status.changes.isEmpty)
        #expect(sandbox.text(of: "mine/list.txt") == "one\ntwo\nthree\n")
        #expect(sandbox.text(of: "trash/list.txt") == "changed\n")
        #expect(sandbox.text(of: "trash/new.txt") == "new\n")
        #expect(sandbox.text(of: "trash/chosen.txt") == "chosen\n")
        #expect(repository.notice?.text == "3 files are back to the last commit")

        try sandbox.write("new\n", to: "mine/later.txt")
        await repository.refresh()
        #expect(await repository.discard(repository.status.changes).value)
        #expect(repository.notice?.text == "later.txt is in the Trash")

        try await sandbox.git("mv", "list.txt", "names.txt", in: "mine")
        await repository.refresh()
        #expect(await repository.discard(repository.status.changes).value)
        #expect(repository.status.changes.isEmpty)
        #expect(sandbox.text(of: "mine/list.txt") == "one\ntwo\nthree\n")
        #expect(sandbox.text(of: "mine/names.txt") == nil)

        try FileManager.default.removeItem(at: sandbox.folder.appending(path: "mine/list.txt"))
        await repository.refresh()
        #expect(repository.status.changes.map(\.kind) == [.deleted])
        #expect(await repository.discard(repository.status.changes).value)
        #expect(sandbox.text(of: "mine/list.txt") == "one\ntwo\nthree\n")
    }

    @Test func onlyWhatIsStillChangedIsDiscarded() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try sandbox.write("good\n", to: "mine/list.txt")
        await repository.refresh()
        // An agent commits the file while the user reads the question.
        let seen = repository.status.changes
        try await sandbox.commit("Agent", in: "mine")
        #expect(await repository.discard(seen).value)
        #expect(repository.notice?.text == "There was nothing to discard any more")
        #expect(sandbox.text(of: "mine/list.txt") == "good\n" && sandbox.text(of: "trash/list.txt") == nil)
    }

    @Test func aNewFileWithTheOldNameGoesToTheTrashToo() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try await sandbox.git("mv", "list.txt", "names.txt", in: "mine")
        try sandbox.write("another\n", to: "mine/list.txt")
        await repository.refresh()
        let renamed = repository.status.changes.filter { $0.kind == .renamed }
        #expect(await repository.discard(renamed).value)
        #expect(repository.status.changes.isEmpty)
        #expect(sandbox.text(of: "mine/list.txt") == "one\ntwo\nthree\n" && sandbox.text(of: "trash/list.txt") == "another\n")
    }

    @Test func nothingIsLostWhenDiscardingFails() async throws {
        // Git puts nothing back while the folder "broken" is there.
        let git: URL = try #require(GitProgram.find(in: "/opt/homebrew/bin:/usr/bin"))
        let sandbox = try GitSandbox(tools: ["git": """
        case "$*" in *restore*) if [ -d "$HOME/broken" ]; then echo "fatal: no" >&2; exit 128; fi;; esac
        exec \(git.path) "$@"
        """])
        let repository = try await sandbox.shop()
        try sandbox.write("changed\n", to: "mine/list.txt")
        try sandbox.write("new\n", to: "mine/new.txt")
        try FileManager.default.createDirectory(atPath: sandbox.path("home/broken"), withIntermediateDirectories: true)
        await repository.refresh()
        let changes = repository.status.changes
        #expect(await repository.discard(changes).value == false)
        #expect(repository.trouble?.title == "No")
        #expect(repository.status.changes == changes && sandbox.text(of: "mine/new.txt") == "new\n")

        // The Trash can refuse one of them, such as on a disk without one.
        let trash = sandbox.service.trash
        sandbox.service.trash = { file in
            guard file.lastPathComponent == "list.txt" else { throw CocoaError(.fileWriteNoPermission) }
            return try trash(file)
        }
        #expect(await repository.discard(changes).value == false)
        #expect(repository.trouble?.title.hasPrefix("The Trash did not take new.txt") == true)
        #expect(repository.status.changes == changes && sandbox.text(of: "mine/list.txt") == "changed\n")
    }

    @Test func diffsShowWhatChanged() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try sandbox.write("one\n2\nthree\n", to: "mine/list.txt")
        try sandbox.write("a\nb", to: "mine/new.txt")
        try Data([0, 1, 2, 3]).write(to: sandbox.folder.appending(path: "mine/picture.bin"))
        await repository.refresh()
        let changes = repository.status.changes
        #expect(changes.map(\.path) == ["list.txt", "new.txt", "picture.bin"])
        let list = try #require(await repository.diff(of: changes[0]))
        #expect(list.lines.map(\.kind) == [.same, .removed, .added, .same])
        #expect(list.lines.map(\.text) == ["one", "two", "2", "three"])
        #expect((list.added, list.removed) == (1, 1))
        #expect(list.lines[1].oldNumber == 2 && list.lines[2].newNumber == 2)
        #expect(await repository.diff(of: changes[1])?.lines.map(\.text) == ["a", "b"])
        #expect(await repository.diff(of: changes[2])?.isBinary == true)

        #expect(await repository.commit("Two").value)
        let last = try #require(await repository.history(1).first)
        let files = await repository.files(in: last)
        #expect(files.map(\.path) == ["list.txt", "new.txt", "picture.bin"])
        #expect(await repository.diff(of: files[0], in: last) == list)
        #expect(await repository.diff(of: files[2], in: last)?.isBinary == true)
        let first = try #require(await repository.history().last)
        let start = try #require(await repository.files(in: first).first)
        #expect(await repository.diff(of: start, in: first)?.added == 3)
    }

    @Test func changesAreSetAsideAndBroughtBack() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try sandbox.write("changed\n", to: "mine/list.txt")
        try sandbox.write("new\n", to: "mine/new.txt")
        #expect(await repository.setAside("Half done").value)
        #expect(repository.status.changes.isEmpty)
        #expect(repository.status.stashes == 1)
        try sandbox.write("other\n", to: "mine/other.txt")
        #expect(await repository.setAside().value)
        var stashes = await repository.stashes()
        #expect(stashes.map(\.title) == ["Changes", "Half done"])
        #expect(stashes.map(\.branch) == ["main", "main"])

        #expect(await repository.bringBack(stashes[1]).value)
        #expect(repository.status.changes.map(\.path) == ["list.txt", "new.txt"])
        #expect(await repository.drop(stashes[0]).value)
        #expect(await repository.stashes().isEmpty)
        let undo = try #require(repository.notice?.action)
        undo.act()
        // Everything waits for what was asked before.
        #expect(await repository.fetch().value)
        stashes = await repository.stashes()
        #expect(stashes.map(\.title) == ["Changes"])
    }
}
