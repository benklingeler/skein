import Foundation
import Testing
@testable import TerminalPrototype

struct GitStatusTests {
    @Test func allKindsOfEntriesAreRead() {
        let hash = String(repeating: "a", count: 40)
        let status = GitStatus([
            "# branch.oid 1a2b3c4d5e", "# branch.head feature/x", "# branch.upstream origin/feature/x", "# branch.ab +2 -3",
            "# stash 4", "1 .M N... 100644 100644 100644 \(hash) \(hash) a file.txt",
            "1 M. N... 100644 100644 100644 \(hash) \(hash) staged.txt",
            "1 MM N... 100644 100644 100644 \(hash) \(hash) both.txt",
            "2 R. N... 100644 100644 100644 \(hash) \(hash) R100 new name.txt", "old name.txt",
            "u UU N... 100644 100644 100644 100644 \(hash) \(hash) \(hash) conflict.txt",
            "1 AD N... 000000 100644 000000 \(hash) \(hash) gone.txt", "? src/new folder/",
        ].joined(separator: "\0") + "\0")
        #expect(status.branch == "feature/x")
        #expect(status.commit == "1a2b3c4d5e")
        #expect(status.upstream == "origin/feature/x")
        #expect((status.ahead, status.behind, status.stashes) == (2, 3, 4))
        #expect(!status.isUpstreamGone)
        #expect(status.changes.map(\.path) == [
            "a file.txt", "both.txt", "conflict.txt", "gone.txt", "new name.txt", "src/new folder/", "staged.txt",
        ])
        #expect(status.changes.map(\.kind)
            == [.modified, .modified, .conflict, .deleted, .renamed, .untracked, .modified])
        #expect(status.changes[4].oldPath == "old name.txt")
        #expect(status.staged.map(\.path) == ["both.txt", "gone.txt", "new name.txt", "staged.txt"])
        #expect(status.changes[1].isPartlyStaged && !status.changes[6].isPartlyStaged)
        #expect(status.conflicts.map(\.name) == ["conflict.txt"])
        #expect(status.changes.filter(\.isFolder).map(\.path) == ["src/new folder/"])
    }

    /// Of a submodule, a commit keeps only where it stands.
    @Test func repositoriesInsideCountAsOneChange() {
        let start = "N... 160000 160000 160000 \(String(repeating: "a", count: 40)) \(String(repeating: "b", count: 40))"
        let status = GitStatus([
            "1 .M \(start.replacing("N...", with: "S.MU")) files inside", "1 .M \(start.replacing("N...", with: "SC..")) moved",
            "1 MM \(start.replacing("N...", with: "S.M.")) chosen, files inside",
            "1 MM \(start.replacing("N...", with: "SC..")) chosen, moved again",
        ].joined(separator: "\0") + "\0")
        #expect(status.changes.map(\.path) == ["chosen, files inside", "chosen, moved again", "moved"])
        #expect(status.changes.map(\.isPartlyStaged) == [false, true, false])
        #expect(status.changes.allSatisfy { $0.isSubmodule })
    }

    @Test func aFileCanHaveTwoEntries() {
        let hash = String(repeating: "a", count: 40)
        let status = GitStatus([
            "1 D. N... 100644 000000 000000 \(hash) \(hash) kept.txt", "? kept.txt",
            "2 RD N... 100644 100644 000000 \(hash) \(hash) R100 odd", "old", "? old",
        ].joined(separator: "\0") + "\0")
        #expect(status.changes.map(\.path) == ["kept.txt", "odd", "old"])
        #expect(status.changes.map(\.kind) == [.deleted, .renamed, .untracked])
        #expect(status.changes[1].paths == ["odd", "old"])
    }

    @Test func aBranchCanBeMissingOnEitherSide() {
        let new = GitStatus("# branch.oid (initial)\0# branch.head main\0# branch.upstream origin/main\0")
        #expect(new.commit == nil && new.branch == "main")
        #expect(!new.isUpstreamGone, "before the first commit, nothing can be gone")
        let gone = GitStatus("# branch.oid 1a2b3c4d5e\0# branch.head x\0# branch.upstream origin/x\0")
        #expect(gone.isUpstreamGone)
        let detached = GitStatus("# branch.oid 1a2b3c4d5e\0# branch.head (detached)\0")
        #expect(detached.branch == nil && detached.headName == "1a2b3c4")
        #expect(GitStatus("") == GitStatus())
    }

    @Test func theNextStepFollowsFromBothSides() {
        func state(_ status: String, remote: Bool = true) -> GitState {
            var state = GitState()
            state.status = GitStatus(status.replacing("|", with: "\0"))
            if remote { state.config = GitConfig("remote.origin.url\ngit@gitlab.com:acme/shop.git\0") }
            return state
        }
        let start = "# branch.oid 1a2b|# branch.head x|"
        #expect(state(start, remote: false).step == .create)
        #expect(state(start).step == .publish)
        var gone = state(start + "# branch.upstream origin/x|")
        #expect(gone.step == .finish)
        gone.defaultBranch = "x"
        #expect(gone.step == .publish, "nobody leaves the default branch behind")
        #expect(state(start + "# branch.upstream origin/x|# branch.ab +0 -0|").step == .fetch)
        #expect(state(start + "# branch.upstream origin/x|# branch.ab +1 -0|").step == .push(1))
        #expect(state(start + "# branch.upstream origin/x|# branch.ab +0 -2|").step == .pull(2))
        #expect(state(start + "# branch.upstream origin/x|# branch.ab +1 -2|").step == .sync(behind: 2, ahead: 1))
        #expect(state("# branch.oid (initial)|# branch.head x|").step == GitState.Step.none, "nothing to push yet")
        #expect(state("# branch.oid 1a2b|# branch.head (detached)|").step == .fetch)
        #expect(state(start + "# branch.upstream origin/team/x|# branch.ab +0 -0|").remoteBranch == "team/x")
    }
}

struct GitDiffTests {
    @Test func linesHaveTheirNumbers() {
        let diff = GitDiff("""
        diff --git a/a.txt b/a.txt
        index 1..2 100644
        --- a/a.txt
        +++ b/a.txt
        @@ -7,3 +7,4 @@ func start() {
         one
        -two
        +2
        +\tnew
         three
        @@ -20 +21 @@
        --- a list item
        +++ another
        \\ No newline at end of file

        """)
        #expect(diff.lines.map(\.kind)
            == [.part, .same, .removed, .added, .added, .same, .part, .removed, .added, .note])
        #expect(diff.lines.map(\.text) == [
            "func start() {", "one", "two", "2", "    new", "three", "", "-- a list item", "++ another", "No newline at end of file",
        ])
        #expect(diff.lines.map(\.oldNumber) == [nil, 7, 8, nil, nil, 9, nil, 20, nil, nil])
        #expect(diff.lines.map(\.newNumber) == [nil, 7, nil, 8, 9, 10, nil, nil, 21, nil])
        #expect((diff.added, diff.removed) == (3, 2))
    }

    @Test(arguments: ["@@ -1,2 +1,2 @@\n one", "@@ -0,0 +1 @@\n+one", "@@ -1 +0,0 @@\n-one"])
    func nothingIsLeftOutAboveTheFirstLine(output: String) {
        #expect(GitDiff(output).lines.map(\.text) == ["one"])
    }

    @Test func filesFromWindowsAreReadLineByLine() {
        let diff = GitDiff("@@ -1,2 +1,2 @@\r\n one\r\n-two\r\n+2\r\n")
        #expect(diff.lines.map(\.text) == ["one", "two", "2"])
        #expect(GitDiff(newFile: Data("a\r\nb\r\n".utf8)).lines.map(\.text) == ["a", "b"])
    }

    @Test func nothingLongSlowsTheWindowDown() {
        let long = GitDiff(newFile: Data((1 ... 5000).map { "line \($0)" }.joined(separator: "\n").utf8))
        #expect(long.lines.count == GitDiff.mostLines)
        #expect(long.hidden == 1000 && long.added == 5000)
        let wide = GitDiff(newFile: Data(String(repeating: "x", count: 100_000).utf8))
        #expect(wide.lines[0].text.count < 700)
        #expect(GitDiff(newFile: Data([0x50, 0x4B, 0, 1])).isBinary)
        #expect(GitDiff(newFile: Data()).lines.isEmpty)
        #expect(GitDiff("diff --git a/x b/x\nBinary files a/x and b/x differ\n").isBinary)
    }
}

struct RemoteAddressTests {
    @Test(arguments: [
        ("git@gitlab.com:acme/web/shop.git", "gitlab.com", "acme/web/shop"),
        ("gitlab.com-work:acme/shop", "gitlab.com-work", "acme/shop"),
        ("ssh://git@git.acme.example:2222/acme/shop.git", "git.acme.example", "acme/shop"),
        ("https://github.com/octo/cat.git", "github.com", "octo/cat"),
        ("https://user:secret@GitHub.com/octo/cat/", "github.com", "octo/cat"),
        ("git@GitLab-Work:acme/shop.git", "GitLab-Work", "acme/shop"),
        ("git@ssh.dev.azure.com:v3/acme/shop/web", "ssh.dev.azure.com", "v3/acme/shop/web"),
    ])
    func addressesAreRead(text: String, host: String, path: String) throws {
        let address = try #require(RemoteAddress(text))
        #expect(address.host == host)
        #expect(address.path == path)
        #expect(!address.text.contains("secret"))
        #expect(address.name == path.split(separator: "/").last.map(String.init))
    }

    @Test(arguments: [
        (RemoteAddress.Access.ssh, "gitlab.com-work", "git@gitlab.com-work:acme/shop.git"),
        (.ssh, "git.acme.example:2222", "ssh://git@git.acme.example:2222/acme/shop.git"),
        (.web, "gitlab.com", "https://gitlab.com/acme/shop.git"),
        (.web, "git.acme.example:8443", "https://git.acme.example:8443/acme/shop.git"),
    ])
    func addressesAreWritten(access: RemoteAddress.Access, server: String, text: String) {
        let address = RemoteAddress(access, at: server, path: "acme/shop")
        #expect(address == RemoteAddress(text) && address.server == server)
    }

    @Test func foldersAndNonsenseAreNoHosts() {
        #expect(RemoteAddress("/Users/a/shop.git")?.access == .file)
        #expect(RemoteAddress("../shop")?.access == .file)
        #expect(RemoteAddress("file:///srv/shop.git")?.access == .file)
        #expect(RemoteAddress("") == nil)
        #expect(RemoteAddress("https://github.com") == nil)
    }

    @Test func pagesFollowTheHost() throws {
        let ssh = SSHConfig("Host gitlab.com-work\n  HostName gitlab.com\n")
        func pages(_ text: String, kind: HostKind? = nil) throws -> HostPages {
            let address = try #require(RemoteAddress(text))
            return try #require(HostPages(address, ssh: ssh, kind: kind))
        }
        let work = try pages("git@gitlab.com-work:acme/web/shop.git")
        #expect(work.start.absoluteString == "https://gitlab.com/acme/web/shop")
        #expect(work.name == "GitLab")
        #expect(work.branch("fix/ä b")?.absoluteString == "https://gitlab.com/acme/web/shop/-/tree/fix/%C3%A4%20b")
        #expect(work.commit("1a2b")?.absoluteString == "https://gitlab.com/acme/web/shop/-/commit/1a2b")
        #expect(work.newRequest(from: "fix/a", into: "main")?.absoluteString
            == "https://gitlab.com/acme/web/shop/-/merge_requests/new?merge_request%5Bsource_branch%5D=fix%2Fa"
            + "&merge_request%5Btarget_branch%5D=main")
        let hub = try pages("https://github.com/octo/cat.git")
        #expect(hub.newRequest(from: "fix", into: "main")?.absoluteString
            == "https://github.com/octo/cat/compare/main...fix?expand=1")
        let azure = try pages("git@ssh.dev.azure.com:v3/acme/My Shop/web")
        #expect(azure.start.absoluteString == "https://dev.azure.com/acme/My%20Shop/_git/web")
        let own = try pages("https://git.acme.example:8443/acme/shop.git", kind: .gitlab)
        #expect(own.start.absoluteString == "https://git.acme.example:8443/acme/shop")
        #expect(own.name == "git.acme.example", "a server of a company is called by its address")
        let key = try #require(RemoteAddress("ssh://git@git.acme.example:2222/acme/shop.git"))
        #expect(HostPages(key, ssh: ssh)?.start.absoluteString == "https://git.acme.example/acme/shop")
        #expect(HostPages(key, ssh: ssh, port: 8443)?.start.absoluteString == "https://git.acme.example:8443/acme/shop")
        let folder = try #require(RemoteAddress("/srv/shop.git"))
        #expect(HostPages(folder, ssh: ssh) == nil)
    }
}

struct GitSettingsTests {
    @Test func namesFromSSHLeadToTheHost() {
        let ssh = SSHConfig("""
        # Work
        Host gitlab.com-work gl
        \tHostName=gitlab.com
        \tIdentityFile ~/.ssh/work
        Host "gitlab.com-home"
            HostName gitlab.com
        Match host *.example !exec "true"
            HostName nowhere
        Host *.acme !bad.acme
            HostName %h.internal
        Host *
            AddKeysToAgent yes
        """)
        #expect(ssh.hostName(of: "gitlab.com-work") == "gitlab.com")
        #expect(ssh.hostName(of: "GitLab.com-Home") == "gitlab.com-home", "ssh does not find this name either")
        #expect(ssh.hostName(of: "GitHub.com") == "github.com")
        #expect(ssh.hostName(of: "git.acme") == "git.acme.internal")
        #expect(ssh.hostName(of: "bad.acme") == "bad.acme")
        #expect(ssh.names(of: "gitlab.com") == ["gitlab.com-work", "gl", "gitlab.com-home"])
        #expect(ssh.names(of: "github.com").isEmpty)
    }

    @Test func otherFilesAreIncluded() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder.appending(path: "conf.d"), withIntermediateDirectories: true)
        try Data("Include conf.d/*.conf\nInclude missing\n".utf8).write(to: folder.appending(path: "config"))
        try Data("Host one\nHostName github.com\n".utf8).write(to: folder.appending(path: "conf.d/a.conf"))
        try Data("Host two\nHostName github.com\n".utf8).write(to: folder.appending(path: "conf.d/b.conf"))
        try Data("Host three\nHostName github.com\n".utf8).write(to: folder.appending(path: "conf.d/c.off"))
        #expect(SSHConfig.load(from: folder.appending(path: "config")).names(of: "github.com") == ["one", "two"])
        #expect(SSHConfig.load(from: folder.appending(path: "nothing")) == SSHConfig())
    }

    @Test func theLastValueCounts() {
        let config = GitConfig([
            "user.name\nAda", "user.email\nada@example.com", "user.email\nada@shop.example", "pull.rebase",
            "remote.origin.url\ngit@github.com:octo/cat.git", "remote.origin.url\ngit@gitlab.com:octo/cat.git",
            "remote.up.stream.url\nhttps://github.com/acme/cat.git",
        ].joined(separator: "\0"))
        #expect(config.identity == GitIdentity(name: "Ada", email: "ada@shop.example"))
        #expect(config.pullStyle(of: nil) == .rebase(keepsMerges: false))
        #expect(config.remotes.map(\.name) == ["origin", "up.stream"])
        #expect(config.remotes[0].address.host == "github.com", "git fetches from the first one")
    }

    @Test func aBranchCanHaveItsOwnWayToPull() {
        let config = GitConfig("pull.rebase\nfalse\0branch.main.rebase\nmerges\0branch.old.rebase\nTrue\0")
        #expect(config.pullStyle(of: "main") == .rebase(keepsMerges: true))
        #expect(config.pullStyle(of: "old") == .rebase(keepsMerges: false))
        #expect(config.pullStyle(of: "new") == .merge)
        #expect(GitConfig("").pullStyle(of: "main") == nil)
    }

    @Test func aBranchHasItsOwnOtherSide() {
        let remotes = "remote.origin.url\ngit@gitlab.com:acme/shop.git\0remote.fork.url\ngit@gitlab.com:ada/shop.git\0"
        let fix = "branch.fix.remote\norigin\0branch.fix.merge\nrefs/heads/main\0"
        let config = GitConfig(
            remotes + fix + "branch.main.remote\nfork\0branch.main.merge\nrefs/heads/main\0branch.fix.2.remote\nfork\0"
        )
        #expect(config.followsItself("main") && !config.canFollowItself("main"))
        #expect(!config.followsItself("fix") && config.canFollowItself("fix"), "it only began at the other one")
        #expect(!config.followsItself("new") && config.canFollowItself("new"))
        #expect(["main", "fix", "fix.2", "new", nil].map { config.remote(of: $0)?.name }
            == ["fork", "origin", "fork", "origin", "origin"])
        #expect(config.settings(of: "fix").map(\.name) == ["branch.fix.remote", "branch.fix.merge"])
        #expect(config.settings(of: "fix").map(\.value) == ["origin", "refs/heads/main"])

        let toFork = GitConfig(remotes + fix + "remote.pushdefault\nfork\0")
        #expect(toFork.remote(of: "fix")?.name == "fork" && toFork.remote(of: "new")?.name == "fork")
        #expect(GitConfig(remotes + fix + "push.default\nupstream\0").followsItself("fix"), "the user wants it so")
        let named = GitConfig(remotes + fix + "push.default\ncurrent\0")
        #expect(!named.canFollowItself("fix") && named.canFollowItself("new"), "following the other one is on purpose")
        #expect(!GitConfig("branch.fix.remote\n.\0branch.fix.merge\nrefs/heads/fix\0").followsItself("fix"))
    }

    @Test func aFileOfARepositoryIsReadWithoutGit() {
        let config = GitConfig(file: """
        [core]
        \tbare = false ; a comment
        [remote "origin"]
        \turl = git@gitlab.com-work:acme/shop.git
        \tfetch = +refs/heads/*:refs/remotes/origin/*
        [User]
            name = "Ada \\"A\\" Example" # me
            email = ada@example.com
        [branch "fix/#1"]
            remote = origin
        """)
        #expect(config["core.bare"] == "false")
        #expect(config.identity == GitIdentity(name: "Ada \"A\" Example", email: "ada@example.com"))
        #expect(config.remotes.map(\.address.path) == ["acme/shop"])
        #expect(config["branch.fix/#1.remote"] == "origin")
    }
}

struct GitFailureTests {
    @Test(arguments: [
        ("git@github.com: Permission denied (publickey).\nfatal: Could not read from remote repository.", .refusedKey),
        ("ssh: Could not resolve hostname github.com: nodename nor servname provided, or not known", .noConnection),
        ("fatal: unable to access 'https://x/': Could not resolve host: x", .noConnection),
        ("fatal: could not read Username for 'https://github.com': terminal prompts disabled", .signedOut),
        ("remote: HTTP Basic: Access denied.\nfatal: Authentication failed for 'https://gitlab.com/a/b.git/'", .signedOut),
        ("Host key verification failed.\nfatal: Could not read from remote repository.", .unknownHost),
        ("ERROR: Repository not found.\nfatal: Could not read from remote repository.", .notThere),
        ("remote: GitLab: You are not allowed to push code to protected branches on this project.", .protected),
        ("remote: error: GH006: Protected branch update failed for refs/heads/main.", .protected),
        (" ! [rejected] main -> main (fetch first)\nerror: failed to push some refs", .behind),
        (" ! [rejected] main -> main (non-fast-forward)", .behind),
        ("CONFLICT (content): Merge conflict in a.txt\nAutomatic merge failed; fix conflicts", .conflicts),
        ("error: Your local changes to the following files would be overwritten by merge:\n\ta.txt", .changesInTheWay),
        ("error: cannot pull with rebase: You have unstaged changes.", .changesInTheWay),
        ("error: you need to resolve your current index first\na.txt: needs merge", .conflicts),
        ("new.txt already exists, no checkout\nerror: could not restore untracked files from stash", .filesThere([])),
        ("fatal: cannot lock ref 'refs/heads/a/b': 'refs/heads/a' exists; cannot create 'refs/heads/a/b'", .nameInTheWay),
        ("fatal: 'fix' is already used by worktree at '/x'", .usedElsewhere),
        ("fatal: Unable to create '/x/.git/index.lock': File exists.", .locked),
        ("*** Please tell me who you are.", .noIdentity),
        ("On branch main\nnothing to commit, working tree clean", .nothingToCommit),
        ("error: the branch 'x' is not fully merged", .unmerged),
        ("fatal: detected dubious ownership in repository at '/x'", .foreignFolder),
        ("fatal: something new", .other),
    ] as [(String, GitFailure.Reason)])
    func theReasonIsFound(text: String, reason: GitFailure.Reason) {
        #expect(GitFailure.reason(in: text) == reason)
    }

    @Test func otherFailuresSayWhatGitSaid() {
        let failure = GitFailure(.other, said: GitFailure.readable("hint: x\r\nReceiving 1%\rReceiving 2%\n\u{1B}[31mfatal: bad thing\u{1B}[m\n"))
        #expect(failure.said == "hint: x\nReceiving 2%\nfatal: bad thing")
        #expect(failure.title() == "Bad thing")
        #expect(GitFailure(.other).title() == "Git ended without saying why")
        #expect(GitFailure(.refusedKey).title(host: "GitLab") == "GitLab does not accept the SSH key of this Mac")
    }
}

struct GitListTests {
    @Test func commitsKeepTheirText() {
        let commits = GitCommit.list([
            "aaaaaaaaaa", "bbbb cccc", "Ada", "ada@example.com", "1700000000", "HEAD -> main, tag: v1.0, origin/main, origin/HEAD",
            "Merge it", "Why it matters\n\nMore.\n", "bbbb", "", "Bo", "bo@example.com", "1600000000", "", "Start", "",
        ].joined(separator: "\0"))
        #expect(commits.map(\.subject) == ["Merge it", "Start"])
        #expect(commits[0].parents == ["bbbb", "cccc"])
        #expect(commits[0].labels == ["main", "v1.0", "origin/main"])
        #expect(commits[0].message == "Merge it\n\nWhy it matters\n\nMore.")
        #expect(commits[1].parents.isEmpty && commits[1].shortHash == "bbbb")
        #expect(GitCommit.list("").isEmpty)
    }

    @Test func whatIsSetAsideHasATitle() {
        let list = GitStash.list([
            "aa", "1700000000", "WIP on main: 1a2b3c4 The last commit", "bb", "1700000000", "On fix/x: Half: done",
            "cc", "1700000000", "autostash",
        ].joined(separator: "\0"))
        #expect(list.map(\.title) == ["Changes", "Half: done", "Changes"])
        #expect(list.map(\.branch) == ["main", "fix/x", nil])
    }

    @Test func branchesTellTheirDistance() throws {
        let list = GitBranch.list([
            ["refs/heads/main", "aa", "origin/main", "ahead 1, behind 12", "1700000000", "*", "/x", "", "Do it"],
            ["refs/heads/old", "bb", "origin/old", "gone", "1700000000", " ", "/y", "", "Old"],
            ["refs/remotes/origin/HEAD", "aa", "", "", "1700000000", " ", "", "refs/remotes/origin/main", "Do it"],
            ["refs/remotes/origin/team/a", "aa", "", "", "1700000000", " ", "", "", "Theirs"],
        ].map { $0.joined(separator: "\0") }.joined(separator: "\n"))
        #expect(list.map(\.name) == ["main", "old", "origin/team/a"])
        let main = try #require(list.first)
        #expect((main.ahead, main.behind, main.isCurrent) == (1, 12, true))
        #expect(main.worktree == nil, "that is this folder")
        #expect(list[1].isUpstreamGone && list[1].worktree == "/y")
        #expect(list[2].localName == "team/a" && list[2].remote == "origin")
    }
}
