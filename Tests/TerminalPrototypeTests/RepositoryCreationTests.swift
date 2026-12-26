import Foundation
import Testing
@testable import TerminalPrototype

/// Someone whose folders follow the groups on GitLab, and whose key has a name of its own in the settings of ssh.
final class Agency {
    let sandbox: GitSandbox
    let host = FakeHost.gitlab([
        ("agency", "Agency"), ("agency/clients", "Clients"), ("agency/clients/acme", "Acme"), ("agency/internal", "Internal"),
    ])
    var service: GitService { sandbox.service }

    /// Without a token, only the key signs in.
    init(hasToken: Bool = true) async throws {
        sandbox = try GitSandbox(
            accounts: AccountStore(vault: MemoryVault(), transport: host.transport),
            ssh: "Host gitlab.com-work\n  HostName gitlab.com\n"
        )
        for path in ["clients/acme/shop", "internal/tools"] {
            try await sandbox.host("agency/" + path)
            try await sandbox.git("clone", "--quiet", "git@gitlab.com-work:agency/\(path).git", "code/\(path)", in: "")
            try await sandbox.git("config", "user.name", "Ada at Work", in: "code/\(path)")
            try await sandbox.git("config", "user.email", "ada@agency.example", in: "code/\(path)")
        }
        service.settings.projectFolders = [sandbox.path("code")]
        await service.list.update()
        if hasToken {
            try await service.accounts.connect(
                HostAccount(kind: .gitlab, host: "gitlab.com", username: "", keeper: .keychain), token: "t0ken"
            )
        }
    }

    /// What the host does when it makes a project.
    func makes(_ path: String) async throws {
        host["POST projects"] = .init(201, #"{"path_with_namespace": "\#(path)", "visibility": "private"}"#)
        try await sandbox.host(path, isEmpty: true)
    }

    func files(of path: String, branch: String = "main") async throws -> [String] {
        try await sandbox.git("ls-tree", "-r", "--name-only", branch, in: "hosts/gitlab.com/\(path).git")
            .split(separator: "\n").map(String.init)
    }
}

@Suite(.takesTurns)
struct RepositoryCreationTests {
    @Test func aFolderGoesToTheGroupOfItsNeighbors() async throws {
        let agency = try await Agency()
        let place = "code/clients/acme/app"
        for file in ["index.html", "package.json", "dist/app.js", ".env", "node_modules/left/index.js"] {
            try agency.sandbox.write("x\n", to: "\(place)/\(file)")
        }
        let (start, folder) = RepositoryCreation.beginning(
            in: agency.sandbox.path(place), repository: nil, service: agency.service
        )
        #expect(start == .folder && folder == agency.sandbox.path(place))
        let creation = RepositoryCreation(start, in: folder, service: agency.service)
        #expect(creation.name == "app" && creation.outer == nil && !creation.canRun)
        await creation.look()
        #expect(creation.target?.owner == "agency/clients/acme")
        #expect(creation.target?.account.sshHost == "gitlab.com-work", "the neighbors know the right key")
        #expect(creation.identity == GitIdentity(name: "Ada at Work", email: "ada@agency.example"))
        #expect(creation.fileCount == 2 && creation.leftOut == ["dist/", "node_modules/", ".env"])
        await creation.checkName()
        #expect(creation.availability == .free && creation.canRun)

        try await agency.makes("agency/clients/acme/app")
        creation.summary = " The app \n"
        await creation.run()?.value
        #expect(creation.failure == nil && creation.isDone)
        #expect(creation.steps == [.local, .commit, .host, .push])
        #expect(agency.host.body(of: "POST projects") == .object([
            "name": "app", "path": "app", "namespace_id": .number(3), "visibility": "private", "description": "The app",
        ]))
        #expect(try await agency.files(of: "agency/clients/acme/app") == [".gitignore", "index.html", "package.json"])
        let remote = try await agency.sandbox.git("config", "remote.origin.url", in: place)
        #expect(remote == "git@gitlab.com-work:agency/clients/acme/app.git")
        #expect(try await agency.sandbox.git("log", "--format=%an <%ae>", in: place) == "Ada at Work <ada@agency.example>")
        let repository = try #require(creation.repository)
        #expect(repository.state.step == .fetch && repository.notice?.text == "app is on GitLab")
        #expect(agency.service.list.repositories.map(\.name) == ["app", "shop", "tools"])
    }

    @Test func aNewClientGetsItsGroup() async throws {
        let agency = try await Agency()
        let creation = RepositoryCreation(.nothing, in: agency.sandbox.path("code/clients/nova"), service: agency.service)
        await creation.look()
        #expect(creation.target?.owner == "agency/clients/nova" && creation.target?.missing == ["nova"], "before the name")
        creation.name = "Web Site"
        agency.host["POST groups"] = .init(
            201, #"{"id": 99, "name": "nova", "full_path": "agency/clients/nova", "visibility": "private"}"#
        )
        try await agency.makes("agency/clients/nova/Web-Site")
        await creation.run()?.value
        #expect(creation.failure == nil && creation.isDone)
        #expect(creation.steps == [.local, .commit, .group("nova"), .host, .push])
        #expect(agency.host.body(of: "POST groups")?["parent_id"] == .number(2))
        #expect(agency.host.body(of: "POST groups")?["visibility"] == "private", "as the repository, for which it is made")
        #expect(agency.host.body(of: "POST projects")?["namespace_id"] == .number(99))
        #expect(agency.sandbox.text(of: "code/clients/nova/Web-Site/README.md") == "# Web Site\n")
        #expect(try await agency.files(of: "agency/clients/nova/Web-Site") == ["README.md"])
        #expect(creation.madeFolder)
    }

    @Test func aGroupThatSomeoneElseMadeIsUsed() async throws {
        let agency = try await Agency()
        let creation = RepositoryCreation(.nothing, in: agency.sandbox.path("code/clients/nova"), service: agency.service)
        await creation.look()
        creation.name = "site"
        #expect(creation.target?.missing == ["nova"])
        agency.host["POST groups"] = .init(400, #"{"message": "Failed to save group {:path=>[\"has already been taken\"]}"}"#)
        await creation.run()?.value
        #expect(creation.failure?.reason == .host(.taken), "someone who may not see the group cannot use it")

        let later = FakeHost.gitlab([("agency/clients", "Clients"), ("agency/clients/Nova", "Nova")])
        for level in [30, 40] { agency.host["GET groups?min_access_level=\(level)"] = later["GET groups?min_access_level=\(level)"] }
        try await agency.makes("agency/clients/Nova/site")
        await creation.run()?.value
        #expect(creation.failure == nil && creation.isDone)
        #expect(agency.host.body(of: "POST projects")?["namespace_id"] == .number(2))
        #expect(creation.repository?.state.remote?.address.path == "agency/clients/Nova/site")
    }

    /// The host can be done with something although its answer never came.
    @Test func aLostAnswerDoesNotStopIt() async throws {
        let agency = try await Agency()
        let creation = RepositoryCreation(.nothing, in: agency.sandbox.path("code/clients/acme"), service: agency.service)
        await creation.look()
        creation.name = "app"
        agency.host["POST projects"] = .init(0)
        await creation.run()?.value
        #expect(creation.failure?.reason == .host(.noConnection))

        agency.host["POST projects"] = .init(400, #"{"message": {"path": ["has already been taken"]}}"#)
        let question = "GET projects/agency%2Fclients%2Facme%2Fapp"
        for other in [#""visibility": "public", "empty_repo": true"#, #""visibility": "private", "empty_repo": false"#] {
            agency.host[question] = .init(200, #"{"path_with_namespace": "agency/clients/acme/app", \#(other)}"#)
            await creation.run()?.value
            #expect(creation.failure?.reason == .host(.taken), "it is not the one that was asked for")
        }
        agency.host[question] = """
        {"path_with_namespace": "agency/clients/acme/app", "visibility": "private", "empty_repo": true}
        """
        try await agency.sandbox.host("agency/clients/acme/app", isEmpty: true)
        await creation.run()?.value
        #expect(creation.failure == nil && creation.isDone)
        #expect(try await agency.files(of: "agency/clients/acme/app") == ["README.md"])
    }

    @Test func aServerOfACompanyKeepsItsPorts() async throws {
        let host = FakeHost.gitlab([("agency", "Agency"), ("agency/web", "Web")])
        let sandbox = try GitSandbox(accounts: AccountStore(vault: MemoryVault(), transport: host.transport))
        try sandbox.write("x\n", to: "code/web/shop/x.txt")
        try await sandbox.git("init", "--quiet", in: "code/web/shop")
        sandbox.service.settings.projectFolders = [sandbox.path("code")]
        try await sandbox.service.accounts.connect(
            HostAccount(kind: .gitlab, host: "git.acme.example:8443", username: "", keeper: .keychain), token: "t0ken"
        )
        for (remote, next) in [
            ("ssh://git@git.acme.example:2222/agency/web/shop.git", "ssh://git@git.acme.example:2222/agency/web/app.git"),
            ("https://git.acme.example:8443/agency/web/shop.git", "https://git.acme.example:8443/agency/web/app.git"),
        ] {
            try await sandbox.git("config", "remote.origin.url", remote, in: "code/web/shop")
            await sandbox.service.list.update()
            let creation = RepositoryCreation(.nothing, in: sandbox.path("code/web"), service: sandbox.service)
            await creation.look()
            creation.name = "app"
            #expect(creation.target?.address(of: "app").text == next)
            #expect(creation.page?.start.absoluteString == "https://git.acme.example:8443/agency/web/app")
        }
    }

    @Test func aShellInLowerCaseLeadsToTheSameGroup() async throws {
        let agency = try await Agency()
        let creation = RepositoryCreation(
            .nothing, in: agency.sandbox.path("CODE/Clients/ACME/"), service: agency.service
        )
        await creation.look()
        creation.name = "app"
        #expect(creation.target?.owner == "agency/clients/acme")
        #expect(creation.root == agency.sandbox.path("code/clients/acme/app"))
    }

    @Test func itGoesOnWhereItStopped() async throws {
        let agency = try await Agency()
        agency.host["POST projects"] = .init(403, #"{"message": "403 Forbidden"}"#)
        let creation = RepositoryCreation(.nothing, in: agency.sandbox.path("code/clients/acme"), service: agency.service)
        await creation.look()
        creation.name = "gift-cards"
        creation.run()
        creation.stop()
        await creation.run()?.value
        while creation.isRunning { await Task.yield() }
        #expect(creation.failure == nil, "stopping is no failure")
        await creation.run()?.value
        #expect(creation.failure?.reason == .host(.forbidden("403 Forbidden")))
        #expect(creation.current == .host && creation.done == [.local, .commit] && !creation.isDone)
        let first = creation.repository?.status.commit
        #expect(first != nil)

        creation.goBack()
        #expect(creation.steps.isEmpty && creation.failure == nil)
        #expect(creation.start == .repository && !creation.canChooseFolder && creation.isNew)
        #expect(creation.folder == agency.sandbox.path("code/clients/acme/gift-cards"))
        creation.name = "vouchers"
        agency.host["POST projects"] = .init(201, #"{"path_with_namespace": "agency/clients/acme/vouchers"}"#)
        await creation.run()?.value
        #expect(creation.steps == [.host, .push] && creation.current == .push)
        #expect(creation.failure?.reason == .notThere, "the folder that stands in for the host is not there yet")

        try await agency.sandbox.host("agency/clients/acme/vouchers", isEmpty: true)
        await creation.run()?.value
        #expect(creation.isDone && creation.repository?.status.commit == first, "nothing was done twice")
        #expect(agency.host.asked.filter { $0.line == "POST projects" }.count == 2)
        #expect(try await agency.files(of: "agency/clients/acme/vouchers") == ["README.md"])
    }

    @Test func aTakenNameIsSeenBefore() async throws {
        let agency = try await Agency()
        let creation = RepositoryCreation(.nothing, in: agency.sandbox.path("code/clients/acme"), service: agency.service)
        await creation.look()
        creation.name = "app"
        let question = "GET projects/agency%2Fclients%2Facme%2Fapp"
        agency.host[question] = #"{"path_with_namespace": "agency/clients/acme/app", "default_branch": "main"}"#
        await creation.checkName()
        #expect(creation.availability == .taken && !creation.canRun)
        #expect(creation.nameProblem == "GitLab already has a repository with this name")
        agency.host[question] = .init(0)
        await creation.checkName()
        #expect(creation.availability == .unknown && creation.canRun, "without an answer, it is tried")

        // One that someone made in the browser has nothing in it yet, and keeps what they chose there.
        #expect(creation.visibility == .private)
        agency.host[question] = #"{"path_with_namespace": "agency/clients/acme/app", "empty_repo": true, "visibility": "public"}"#
        await creation.checkName()
        #expect(creation.availability == .unused && creation.canRun)
        #expect(creation.visibility == .public && creation.existing?.name == "app")
        creation.name = "apps"
        await creation.checkName()
        #expect(creation.availability == .free && creation.visibility == .private && creation.existing == nil)
        creation.name = "app"
        await creation.checkName()
        try await agency.sandbox.host("agency/clients/acme/app", isEmpty: true)
        await creation.run()?.value
        #expect(creation.isDone && creation.steps == [.local, .commit, .push])
    }

    @Test func aPlaceCanAllowLessThanWhatWasChosen() async throws {
        let agency = try await Agency()
        let creation = RepositoryCreation(.nothing, in: agency.sandbox.path("code/clients/acme"), service: agency.service)
        await creation.look()
        let account = try #require(agency.service.accounts.accounts.first)
        guard case let .success(places) = creation.places[account.id] else { throw HostFailure.notThere }
        let own = try #require(places.first { $0.isPersonal })
        let group = creation.destination
        creation.choose(.host(RepositoryTarget(account: account, place: own)))
        #expect(creation.visibility == .private)
        creation.visibility = .public
        #expect(creation.visibility == .public)
        creation.choose(group)
        #expect(creation.visibility == .private, "the group is private")
        creation.choose(.host(RepositoryTarget(account: account, place: own)))
        #expect(creation.visibility == .public)
    }

    @Test func namesThatDoNotWorkAreExplained() async throws {
        let agency = try await Agency()
        let creation = RepositoryCreation(.nothing, in: agency.sandbox.path("code/clients/acme"), service: agency.service)
        await creation.look()
        #expect(creation.nameProblem == nil && !creation.canRun)
        creation.name = "shop"
        #expect(creation.nameProblem?.hasSuffix("code/clients/acme/shop is already there") == true)
        creation.name = "page.git"
        #expect(creation.nameProblem == "The name cannot end in .git")
        creation.name = "Größe & Farbe"
        #expect(creation.nameProblem == nil && creation.root.hasSuffix("/clients/acme/Grosse-Farbe"))
    }

    @Test func aRepositoryCanStayOnThisMac() async throws {
        let sandbox = try GitSandbox()
        try sandbox.write("x\n", to: "code/x.txt")
        sandbox.service.settings.projectFolders = [sandbox.path("code")]
        let creation = RepositoryCreation(.nothing, in: sandbox.path("code"), service: sandbox.service)
        await creation.look()
        creation.name = "Notes"
        #expect(creation.destination == .nowhere && creation.suggestions.isEmpty)
        creation.startsWithReadme = false
        await creation.run()?.value
        #expect(creation.steps == [.local] && creation.isDone)
        #expect(creation.repository?.notice?.text == "Notes is a repository now")
        #expect(creation.repository?.status.commit == nil)
        #expect(sandbox.service.list.repositories.map(\.name) == ["Notes"])
    }

    @Test func aKeyIsEnoughForGitLab() async throws {
        let agency = try await Agency(hasToken: false)
        let creation = RepositoryCreation(.nothing, in: agency.sandbox.path("code/internal"), service: agency.service)
        await creation.look()
        creation.name = "wiki"
        #expect(creation.target?.owner == "agency/internal" && creation.target?.isMadeByPush == true)
        await creation.checkName()
        #expect(creation.availability == .unknown && creation.canRun)
        try await agency.sandbox.host("agency/internal/wiki", isEmpty: true)
        await creation.run()?.value
        #expect(creation.steps == [.local, .commit, .push] && creation.isDone)
        #expect(agency.host.asked.isEmpty)

        // Nobody can make a group with a key.
        let other = RepositoryCreation(.nothing, in: agency.sandbox.path("code/clients/nova"), service: agency.service)
        await other.look()
        other.name = "site"
        #expect(other.destination == .nowhere)
    }

    @Test func itBeginsWithWhatIsThere() async throws {
        let agency = try await Agency()
        try agency.sandbox.write("x\n", to: "code/new/x.txt")
        func beginning(_ place: String, _ repository: GitFolder? = nil) -> [String] {
            let (start, folder) = RepositoryCreation.beginning(in: place, repository: repository, service: agency.service)
            return ["\(start)", folder]
        }
        let shop = try #require(GitFolder(root: agency.sandbox.path("code/clients/acme/shop")))
        #expect(beginning(shop.root + "/src", shop) == ["nothing", agency.sandbox.path("code/clients/acme")])
        #expect(beginning(agency.sandbox.path("code/clients")) == ["nothing", agency.sandbox.path("code/clients")])
        #expect(beginning(agency.sandbox.path("code/new")) == ["folder", agency.sandbox.path("code/new")])
        #expect(beginning(NSHomeDirectory()) == ["nothing", agency.sandbox.path("code")], "nobody wants all of it")
    }

    @Test func aRepositoryAroundItIsNoticed() async throws {
        let agency = try await Agency()
        let shop = agency.sandbox.path("code/clients/acme/shop")
        try agency.sandbox.write("x\n", to: "code/clients/acme/shop/docs/x.txt")
        #expect(RepositoryCreation(.nothing, in: shop, service: agency.service).outer == "shop")
        #expect(RepositoryCreation(.folder, in: shop + "/docs", service: agency.service).outer == "shop")
        let creation = RepositoryCreation(.folder, in: agency.sandbox.path("code"), service: agency.service)
        #expect(creation.outer == nil)
        creation.take(shop)
        #expect(creation.start == .repository && creation.outer == nil && creation.name == "shop")
        await creation.look()
        #expect(creation.folderProblem == "shop is already connected to agency/clients/acme/shop" && !creation.canRun)
    }

    @Test func aRepositoryIsPublishedWithItsMainBranch() async throws {
        let agency = try await Agency()
        let place = "code/internal/wiki"
        try agency.sandbox.write("# Wiki\n", to: "\(place)/README.md")
        try await agency.sandbox.git("init", "--quiet", in: place)
        try await agency.sandbox.commit("Pages", in: place)
        try await agency.sandbox.git("switch", "--quiet", "--create", "draft", in: place)
        try agency.sandbox.write("x\n", to: "\(place)/x.md")
        try await agency.sandbox.commit("Draft", in: place)
        let repository = try await agency.sandbox.repository(place)
        #expect(repository.state.step == .create)
        let creation = RepositoryCreation(publishing: repository)
        #expect(!creation.isNew && creation.name == "wiki" && creation.repository === repository)
        await creation.look()
        #expect(creation.target?.owner == "agency/internal" && !creation.needsCommit && creation.folderProblem == nil)
        try await agency.makes("agency/internal/wiki")
        await creation.run()?.value
        #expect(creation.failure == nil && creation.steps == [.host, .push] && creation.isDone)
        #expect(try await agency.files(of: "agency/internal/wiki") == ["README.md"])
        #expect(try await agency.files(of: "agency/internal/wiki", branch: "draft") == ["README.md", "x.md"])
        #expect(repository.status.upstream == "origin/draft" && repository.state.defaultBranch == "main")
    }

    @Test func choicesStayAsTheyWere() async throws {
        let agency = try await Agency()
        try agency.sandbox.write("KEY=1\n", to: "code/new/.env")
        try agency.sandbox.write("x\n", to: "code/new/x.txt")
        let creation = RepositoryCreation(.folder, in: agency.sandbox.path("code/new"), service: agency.service)
        await creation.look()
        #expect(creation.leftOut == [".env"] && creation.fileCount == 1)
        creation.leftOut = []
        creation.choose(.nowhere)
        creation.choose(nil as GitIdentity?)
        try agency.sandbox.write("x\n", to: "code/new/server.pem")
        await creation.look()
        #expect(creation.leftOut == ["/server.pem"] && creation.fileCount == 2, "only what is new")
        #expect(creation.destination == .nowhere && creation.identity == nil)
        await creation.run()?.value
        #expect(creation.isDone)
        #expect(try await agency.sandbox.git("ls-files", in: "code/new") == ".env\n.gitignore\nx.txt")
    }

    /// The list of git only counts for new files.
    @Test func whatWasAddedBeforeStaysOutToo() async throws {
        let agency = try await Agency()
        let place = "code/clients/acme/app"
        for file in [".env", "index.js", "web/node_modules/left/index.js", "inner/x.txt"] {
            try agency.sandbox.write("x\n", to: "\(place)/\(file)")
        }
        try await agency.sandbox.git("init", "--quiet", in: "\(place)/inner")
        try await agency.sandbox.commit("Inside", in: "\(place)/inner")
        try await agency.sandbox.git("init", "--quiet", in: place)
        try await agency.sandbox.git("add", "--all", in: place)
        try agency.sandbox.write("changed\n", to: "\(place)/.env")
        let creation = RepositoryCreation(.repository, in: agency.sandbox.path(place), service: agency.service)
        await creation.look()
        #expect(creation.leftOut == [".env", "node_modules/", "/inner/"] && creation.fileCount == 1)
        try await agency.makes("agency/clients/acme/app")
        await creation.run()?.value
        #expect(creation.failure == nil && creation.isDone)
        #expect(try await agency.files(of: "agency/clients/acme/app") == [".gitignore", "index.js"])
        #expect(agency.sandbox.text(of: "\(place)/.env") == "changed\n", "they stay in the folder")
        #expect(agency.sandbox.text(of: "\(place)/inner/x.txt") == "x\n")
    }

    @Test func whatWasReadBelongsToTheFolder() async throws {
        let sandbox = try GitSandbox(tools: ["git": """
        case $PWD in */slow*) sleep 1;; esac
        exec env PATH=/opt/homebrew/bin:/usr/bin:/bin git "$@"
        """])
        for file in ["slow/.env", "slow/a.txt", "slow/b.txt", "quick/server.pem"] { try sandbox.write("x\n", to: "code/\(file)") }
        sandbox.service.settings.projectFolders = [sandbox.path("code")]
        let creation = RepositoryCreation(.folder, in: sandbox.path("code/slow"), service: sandbox.service)
        let first = Task { await creation.look() }
        try await Task.sleep(for: .milliseconds(100))
        creation.take(sandbox.path("code/quick"))
        await creation.look()
        #expect(creation.leftOut == ["/server.pem"] && creation.fileCount == 0)
        await first.value
        #expect(creation.leftOut == ["/server.pem"] && creation.fileCount == 0 && creation.name == "quick")
    }

    @Test func aNewAccountIsAReasonToLookAgain() async throws {
        let agency = try await Agency(hasToken: false)
        let creation = RepositoryCreation(.nothing, in: agency.sandbox.path("code/clients/acme"), service: agency.service)
        let before = try #require(creation.subject)
        try await agency.service.accounts.connect(
            HostAccount(kind: .gitlab, host: "gitlab.com", username: "", keeper: .keychain), token: "t0ken"
        )
        #expect(creation.subject != before)
        await creation.look()
        #expect(creation.places.count == 1 && creation.target?.isMadeByPush == false)
    }

    @Test func gitNeedsANameForTheCommit() async throws {
        let sandbox = try GitSandbox()
        try await sandbox.git("config", "--global", "--remove-section", "user", in: "")
        try sandbox.write("x\n", to: "code/new/x.txt")
        sandbox.service.settings.projectFolders = [sandbox.path("code")]
        let creation = RepositoryCreation(.folder, in: sandbox.path("code/new"), service: sandbox.service)
        await creation.look()
        #expect(creation.needsIdentity && !creation.canRun)
        creation.choose(GitIdentity(name: "Ada", email: "ada@home.example"))
        #expect(creation.canRun)
        await creation.run()?.value
        #expect(creation.isDone)
        #expect(try await sandbox.git("log", "--format=%an <%ae>", in: "code/new") == "Ada <ada@home.example>")
    }

    @Test func missingGroupsAreNoted() throws {
        let account = HostAccount(kind: .gitlab, host: "gitlab.com", username: "ada", keeper: .keychain)
        let places = [
            HostPlace(path: "agency", name: "Agency", takesRepositories: false, takesGroups: true),
            HostPlace(path: "agency/Web", name: "Web", takesGroups: false),
        ]
        func target(_ path: String) -> RepositoryTarget? { RepositoryTarget(path, of: account, in: places) }
        #expect(target("agency") == nil, "nobody may add a repository there")
        #expect(target("agency/web")?.missing == [] && target("agency/web")?.owner == "agency/Web")
        #expect(target("agency/web/new") == nil, "nobody may add a group there")
        let new = try #require(target("agency/clients/nova"))
        #expect(new.place.path == "agency" && new.missing == ["clients", "nova"])
        #expect(new.address(of: "shop").text == "https://gitlab.com/agency/clients/nova/shop.git")
        #expect(target("elsewhere") == nil)
    }
}

@Suite(.takesTurns)
struct FolderContentTests {
    @Test func whatProgramsMakeIsLeftOut() async throws {
        let sandbox = try GitSandbox()
        for file in [
            "readme.txt", "package.json", "src/index.js", "node_modules/a/index.js", "web/node_modules/b/index.js",
            "dist/index.js", "target/plan.md", ".DS_Store", "src/.DS_Store", "logs/today.log", ".venv/lib/x.py",
        ] { try sandbox.write("x\n", to: "new/\(file)") }
        try sandbox.write("logs/\n.venv/\n", to: "new/.gitignore")
        let before = try FileManager.default.subpathsOfDirectory(atPath: sandbox.path("new"))
        let content = try await FolderContent.read(sandbox.path("new"), with: #require(sandbox.service.program))
        #expect(content.suspects.map(\.pattern) == [".DS_Store", "dist/", "node_modules/"], "the rest is ignored already")
        #expect(content.suspects.allSatisfy { $0.reason == .made })
        #expect(content.files == 5 && content.hasReadme, "a target without a program that builds into it is no build")
        #expect(try FileManager.default.subpathsOfDirectory(atPath: sandbox.path("new")) == before)
    }

    @Test func aFolderWithTheNameOfABuildStays() async throws {
        let sandbox = try GitSandbox()
        for file in ["web/package.json", "web/dist/index.js", "notes/dist/plan.md"] {
            try sandbox.write("x\n", to: "new/\(file)")
        }
        let content = try await FolderContent.read(sandbox.path("new"), with: #require(sandbox.service.program))
        #expect(content.suspects == [.init(pattern: "/web/dist/", name: "web/dist", reason: .made)])
        #expect(content.files == 2)
    }

    @Test func whatHostsShouldNotGetIsNoted() async throws {
        let sandbox = try GitSandbox()
        for file in [".env", "api/.env", "api/.env.example", "keys/[a] server.key", "inner/x.txt", "x.txt"] {
            try sandbox.write("x\n", to: "new/\(file)")
        }
        try await sandbox.git("init", "--quiet", in: "new/inner")
        try sandbox.write("", to: "new/film.mov")
        let film = try FileHandle(forWritingTo: sandbox.folder.appending(path: "new/film.mov"))
        try film.truncate(atOffset: 100_000_001)
        try film.close()
        let content = try await FolderContent.read(sandbox.path("new"), with: #require(sandbox.service.program))
        #expect(Set(content.suspects) == [
            .init(pattern: ".env", name: ".env", reason: .secret),
            .init(pattern: #"/keys/\[a\] server.key"#, name: "[a] server.key", reason: .secret),
            .init(pattern: "/inner/", name: "inner", reason: .repository),
            .init(pattern: "/film.mov", name: "film.mov", reason: .large(100_000_001)),
        ])
        #expect(content.files == 2 && !content.hasReadme)
    }

    /// Someone who chose them on purpose has them in the list of submodules.
    @Test func submodulesAreMeantToBeThere() async throws {
        let sandbox = try GitSandbox()
        try await sandbox.git("config", "--global", "protocol.file.allow", "always", in: "")
        try await sandbox.host("acme/fonts")
        try sandbox.write("x\n", to: "new/x.txt")
        try await sandbox.git("init", "--quiet", in: "new")
        try await sandbox.git("submodule", "add", "--quiet", "git@gitlab.com:acme/fonts.git", "fonts", in: "new")
        let content = try await FolderContent.read(sandbox.path("new"), with: #require(sandbox.service.program))
        #expect(content.suspects.isEmpty && content.files == 3)
    }

    @Test func anEmptyFolderHasNothing() async throws {
        let sandbox = try GitSandbox()
        try await sandbox.git("init", "--quiet", "new", in: "")
        let content = try await FolderContent.read(sandbox.path("new"), with: #require(sandbox.service.program))
        #expect(content.isEmpty)
        await #expect(throws: (any Error).self) {
            try await FolderContent.read(sandbox.path("missing"), with: #require(sandbox.service.program))
        }
    }
}
