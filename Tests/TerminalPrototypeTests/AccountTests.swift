import Foundation
import Testing
@testable import TerminalPrototype

struct AccountToolsTests {
    private let ssh = SSHConfig("Host gitlab.com-work\n  HostName gitlab.com\nHost gitlab.com-home\n  HostName gitlab.com\n")

    @Test func accountsOnThisMacAreFound() async throws {
        let programs = try FakeAgents([
            "gh": """
            [ "$2" = status ] && printf 'github.com\\n  ✓ Logged in to github.com account octo (keyring)\\n'
            [ "$2" = token ] && printf 'gh-%s\\n' "$6"
            """,
            "glab": """
            [ "$2" = status ] && printf '  ✓ Logged in to gitlab.com as tanuki.work (/x/config.yml)\\n' >&2
            [ "$2" = get ] && printf 'gl-%s\\n' "$5"
            """,
            "ssh": """
            for name; do :; done
            case $name in
                ssh://git@github.com) echo "Hi octo! You've successfully authenticated, but GitHub does not provide shell access." >&2; exit 1;;
                ssh://git@gitlab.com-work) echo "Welcome to GitLab, @tanuki.work!";;
                ssh://git@gitlab.com-home) echo "Welcome to GitLab, @tanuki!";;
                *) echo "git@x: Permission denied (publickey)." >&2; exit 255;;
            esac
            """,
        ])
        defer { programs.remove() }
        let tools = AccountTools(path: programs.path, environment: [:])
        let found = await tools.findAccounts(ssh: ssh)
        #expect(found.map(\.username) == ["octo", "tanuki.work", "tanuki"])
        #expect(found.map(\.keeper) == [.gh, .glab, .none])
        #expect(found.map(\.sshHost) == ["github.com", "gitlab.com-work", "gitlab.com-home"])
        #expect(found.map(\.kind) == [.github, .gitlab, .gitlab])
        #expect(await tools.token(for: found[0]) == "gh-octo")
        #expect(await tools.token(for: found[1]) == "gl-gitlab.com")
        #expect(await tools.token(for: found[2]) == nil)
    }

    /// Glab only tells about the host of the folder that it runs in, unless it is asked for all of them.
    @Test(arguments: [true, false])
    func allHostsOfGlabAreFound(knowsAll: Bool) async throws {
        let all = knowsAll
            ? "printf '  ✓ Logged in to gitlab.com as tanuki (x)\\n  ✓ Logged in to git.acme.example as tanuki.work (x)\\n' >&2"
            : "echo 'Unknown flag: --all' >&2; exit 1"
        let programs = try FakeAgents(["gh": "exit 1", "ssh": "exit 255", "glab": """
        if [ "$3" = --all ]; then \(all); else printf '  ✓ Logged in to gitlab.com as tanuki (x)\\n' >&2; fi
        """])
        defer { programs.remove() }
        let found = await AccountTools(path: programs.path, environment: [:]).findAccounts(ssh: SSHConfig())
        #expect(found.map(\.host) == (knowsAll ? ["gitlab.com", "git.acme.example"] : ["gitlab.com"]))
    }

    /// A sign-in in the browser gives a token that runs out after two hours, and glab renews it when it asks the host.
    @Test(arguments: [true, false])
    func glabRenewsATokenThatRunsOut(runsOut: Bool) async throws {
        let programs = try FakeAgents(["glab": """
        case "$*" in
            "config get is_oauth2 --host gitlab.com") echo \(runsOut ? "true" : "");;
            "auth status --hostname gitlab.com") touch "$0.renewed";;
            "config get token --host gitlab.com") [ -e "$0.renewed" ] && echo new || echo old;;
            *) exit 1;;
        esac
        """])
        defer { programs.remove() }
        let account = HostAccount(kind: .gitlab, host: "gitlab.com", username: "tanuki", keeper: .glab)
        let token = await AccountTools(path: programs.path, environment: [:]).token(for: account)
        #expect(token == (runsOut ? "new" : "old"))
    }

    @Test func aMacWithoutToolsHasNone() async throws {
        let programs = try FakeAgents(["gh": "exit 1", "glab": "exit 1", "ssh": "exit 255"])
        defer { programs.remove() }
        #expect(await AccountTools(path: programs.path, environment: [:]).findAccounts(ssh: ssh).isEmpty)
    }

    @Test func greetingsAreRead() {
        #expect(AccountTools.username(in: "Hi octo-cat! You've successfully authenticated, but")?.username == "octo-cat")
        #expect(AccountTools.username(in: "Hi acme/shop! You've successfully authenticated, but") == nil, "a key for one repository")
        #expect(AccountTools.username(in: "Welcome to GitLab, @a.b-c_d!")?.username == "a.b-c_d")
        #expect(AccountTools.username(in: "Welcome to the machine") == nil)
        let two = """
        github.com
          ✓ Logged in to github.com account octo (keyring)
          ✓ Logged in to github.com account Octo (keyring)
        github.acme.example
          ✓ Logged in to github.acme.example account octo-work (GH_TOKEN)
        """
        #expect(AccountTools.accounts(in: two, kind: .github, keeper: .gh).map(\.host) == ["github.com", "github.acme.example"])
    }
}

struct AccountStoreTests {
    private let host = FakeHost([
        "GET user": #"{"id": 7, "login": "octo", "name": "Octo Cat"}"#,
        "GET user/memberships/orgs": #"[{"role": "admin", "organization": {"login": "Acme"}}]"#,
        "GET orgs/Acme": #"{"login": "Acme"}"#,
    ])
    private let vault = MemoryVault()

    private func new(_ kind: HostKind = .github, _ host: String = "github.com", ssh: String? = nil) -> HostAccount {
        HostAccount(kind: kind, host: host, username: "", keeper: .none, sshHost: ssh)
    }

    @Test func anAccountIsConnectedAndKept() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = AccountStore(file: file, vault: vault, transport: host.transport)
        let account = try await store.connect(new(ssh: "github.com"), token: "s3cret")
        #expect(account.username == "octo" && account.name == "Octo Cat")
        #expect(account.keeper == .keychain)
        #expect(account.owners == ["Acme", "octo"])
        #expect(vault.token(for: account) == "s3cret")
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(!text.contains("s3cret"))

        let later = AccountStore(file: file, vault: vault, transport: host.transport)
        #expect(later.accounts == [account])
        #expect(await later.token(for: account) == "s3cret")
        // The same account again gets the new token and keeps its other settings.
        let again = try await later.connect(new(), token: "n3w")
        #expect(later.accounts.count == 1 && again.id == account.id && again.sshHost == "github.com")
        #expect(vault.token(for: account) == "n3w")
        later.remove(again)
        #expect(later.accounts.isEmpty && vault.token(for: account) == nil)
    }

    @Test func aWrongTokenConnectsNothing() async throws {
        let store = AccountStore(vault: vault, transport: host.transport)
        host["GET user"] = .init(401)
        await #expect(throws: HostFailure.signedOut) { try await store.connect(new(), token: "wrong") }
        #expect(store.accounts.isEmpty && store.signedOut.isEmpty)
        let account = HostAccount(kind: .github, host: "github.com", username: "octo", keeper: .keychain)
        #expect(vault.token(for: account) == nil)
    }

    @Test func theTokenOfSomeoneElseChangesNothing() async throws {
        let store = AccountStore(vault: vault, transport: host.transport)
        let account = try await store.connect(new(ssh: "github.com"), token: "s3cret")
        host["GET user"] = #"{"id": 8, "login": "mona"}"#
        await #expect(throws: AccountStore.WrongAccount(username: "mona")) { try await store.connect(account, token: "other") }
        #expect(store.accounts == [account] && vault.token(for: account) == "s3cret")
        #expect(await store.token(for: account) == "s3cret")
        host["GET user"] = .init(0)
        await #expect(throws: HostFailure.noConnection) { try await store.connect(account, token: "other") }
        #expect(store.accounts == [account] && vault.token(for: account) == "s3cret")
        #expect(await store.token(for: account) == "s3cret")
    }

    @Test func aCancelledSignInKeepsNothing() async throws {
        let store = AccountStore(vault: vault, transport: host.transport)
        host["GET user"] = .init(200, #"{"id": 7, "login": "octo"}"#, after: .seconds(20))
        let work = Task { try await store.connect(new(), token: "s3cret") }
        while host.asked.isEmpty { await Task.yield() }
        work.cancel()
        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(store.accounts.isEmpty)
        let account = HostAccount(kind: .github, host: "github.com", username: "octo", keeper: .keychain)
        #expect(vault.token(for: account) == nil)
    }

    @Test func aTokenThatRanOutIsNoted() async throws {
        let store = AccountStore(vault: vault, transport: host.transport)
        let account = try await store.connect(new(), token: "old")
        host["GET user"] = .init(401)
        await #expect(throws: HostFailure.signedOut) { try await store.ask(account) { try await $0.user() } }
        #expect(store.signedOut == [account.id])
        host["GET user"] = #"{"id": 7, "login": "octo"}"#
        try await store.connect(new(), token: "new")
        #expect(store.signedOut.isEmpty)
    }

    @Test func aToolGivesANewTokenOnItsOwn() async throws {
        let programs = try FakeAgents(["gh": """
        n=$(cat "$0.count" 2>/dev/null || echo 0); n=$((n + 1)); echo $n > "$0.count"; echo "token-$n"
        """])
        defer { programs.remove() }
        let store = AccountStore(vault: vault, transport: { [host] request in
            // Only the second token works.
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer token-1" { host["GET user"] = .init(401) }
            else { host["GET user"] = #"{"id": 7, "login": "octo"}"# }
            return try await host.transport(request)
        }) { AccountTools(path: programs.path, environment: [:]) }
        let account = HostAccount(kind: .github, host: "github.com", username: "octo", keeper: .gh)
        store.update(account)
        #expect(try await store.ask(account) { try await $0.user() }.username == "octo")
        #expect(await store.token(for: account) == "token-2")
        #expect(store.signedOut.isEmpty)
    }

    @Test func manyAskForTheTokenOnce() async throws {
        let programs = try FakeAgents(["gh": #"echo x >> "$0.count"; sleep 0.2; echo token"#])
        defer { programs.remove() }
        let store = AccountStore(vault: vault, transport: host.transport) {
            AccountTools(path: programs.path, environment: [:])
        }
        let account = HostAccount(kind: .github, host: "github.com", username: "octo", keeper: .gh)
        store.update(account)
        let questions = (1 ... 3).map { _ in Task { await store.token(for: account) } }
        for question in questions { #expect(await question.value == "token") }
        #expect(try String(contentsOf: programs.folder.appending(path: "gh.count"), encoding: .utf8) == "x\n")
    }

    @Test func aRepositoryFindsItsAccount() throws {
        let ssh = SSHConfig("Host gitlab.com-work\n  HostName gitlab.com\nHost gitlab.com-home\n  HostName gitlab.com\n")
        let store = AccountStore()
        func account(_ username: String, _ host: String = "gitlab.com", ssh: String? = nil, owners: [String] = []) -> HostAccount {
            HostAccount(
                kind: HostKind(host: host), host: host, username: username, keeper: .none, sshHost: ssh, owners: owners
            )
        }
        store.update(account("work", ssh: "gitlab.com-work", owners: ["work", "acme"]))
        store.update(account("home", ssh: "gitlab.com-home", owners: ["home"]))
        store.update(account("octo", "github.com"))
        func owner(_ text: String) throws -> String? {
            let address = try #require(RemoteAddress(text))
            return store.account(for: address, ssh: ssh)?.username
        }
        #expect(try owner("git@gitlab.com-home:acme/shop.git") == "home", "the name in the address says it exactly")
        #expect(try owner("https://gitlab.com/Acme/web/shop.git") == "work")
        #expect(try owner("git@gitlab.com:home/x.git") == "home")
        #expect(try owner("https://gitlab.com/other/x.git") == nil, "it could be either")
        #expect(try owner("https://github.com/other/x.git") == "octo", "there is only one")
        #expect(try owner("https://bitbucket.org/acme/x.git") == nil)
        #expect(try owner("/srv/x.git") == nil)
        #expect(try owner("https://github.com:8443/octo/x.git") == nil, "another port is another server")
        #expect(try owner("https://github.com:443/other/x.git") == "octo")
        // A repository can say itself whose it is.
        let shared = try #require(RemoteAddress("https://gitlab.com/acme/x.git"))
        #expect(store.account(for: shared, ssh: ssh, named: "Home")?.username == "home")
        #expect(store.account(for: shared, ssh: ssh, named: "nobody")?.username == "work")
    }

    @Test func addressesUseTheWayInOfTheAccount() {
        var account = HostAccount(kind: .gitlab, host: "git.acme.example:8443", username: "a", keeper: .keychain)
        #expect(account.address(of: "acme/shop").text == "https://git.acme.example:8443/acme/shop.git")
        account.sshHost = "work"
        #expect(account.address(of: "acme/shop").text == "git@work:acme/shop.git")
        account.sshHost = "git.acme.example:2222"
        #expect(account.address(of: "acme/shop").text == "ssh://git@git.acme.example:2222/acme/shop.git")
        #expect(account.hostTitle == "git.acme.example:8443")
        #expect(HostAccount.tokenPage(kind: .gitlab, host: "gitlab.com")?.query() == "name=Skein&scopes=api")
    }

    @Test func problemsAreShownBeforeSomethingFails() async throws {
        let store = AccountStore(vault: vault, transport: host.transport)
        let now = try Date("2026-12-01T12:00:00Z", strategy: .iso8601)
        func problem(scopes: String? = nil, expires: String? = nil) async throws -> AccountProblem? {
            var headers: [String: String] = [:]
            headers["X-OAuth-Scopes"] = scopes
            headers["GitHub-Authentication-Token-Expiration"] = expires
            host["GET user"] = .init(200, #"{"id": 7, "login": "octo"}"#, headers)
            return AccountProblem(try await store.connect(new(), token: "t0ken"), in: store, now: now)
        }
        #expect(try await problem() == nil, "a token that says nothing about its rights can have them")
        #expect(try await problem(scopes: "gist, repo") == nil)
        #expect(try await problem(scopes: "gist, read:org")?.text
            == "The token cannot create repositories. It needs the right “repo”.")
        #expect(try await problem(expires: "2027-03-01 12:00:00 UTC") == nil)
        #expect(try await problem(expires: "2026-12-09 12:00:00 UTC")?.text == "The token runs out on December 9")

        var account = try #require(store.accounts.first)
        host["GET user"] = .init(401)
        await #expect(throws: HostFailure.signedOut) { try await store.ask(account) { try await $0.user() } }
        let old = try #require(AccountProblem(account, in: store, now: now))
        #expect(old.text == "The token no longer works" && old.canSignIn)
        account.keeper = .gh
        let tool = try #require(AccountProblem(account, in: store, now: now))
        #expect(tool.text.contains("“gh auth login”") && !tool.canSignIn, "gh keeps the token")
    }

    @Test func theWayInIsShown() {
        var account = HostAccount(kind: .gitlab, host: "gitlab.com", username: "a", keeper: .glab)
        #expect(account.wayIn == "gitlab.com, signed in with glab")
        account.sshHost = "gitlab.com"
        #expect(account.wayIn == "gitlab.com, signed in with glab, SSH key")
        (account.keeper, account.sshHost) = (.none, "gitlab.com-work")
        #expect(account.wayIn == "gitlab.com, SSH key of gitlab.com-work")
        (account.keeper, account.sshHost) = (.keychain, nil)
        #expect(account.wayIn == "gitlab.com, token in the keychain")
    }

    @Test func gitSignsInWithTheAccount() async throws {
        let ssh = SSHConfig()
        let store = AccountStore(vault: vault, transport: host.transport)
        let service = GitService(accounts: store, environment: ["PATH": "/usr/bin"]) { ssh }
        try await store.connect(new(), token: "s3cret")
        func signIn(to text: String) async throws -> [String: String] {
            let address = try #require(RemoteAddress(text))
            return await service.access(to: address, as: store.account(for: address, ssh: ssh))
        }
        let access = try await signIn(to: "https://github.com/octo/cat.git")
        #expect(access["SKEIN_USER"] == "octo" && access["SKEIN_TOKEN"] == "s3cret")
        for other in ["git@github.com:octo/cat.git", "https://gitlab.com/octo/cat.git", "https://github.com:8443/octo/cat.git"] {
            let none = try await signIn(to: other)
            #expect(none.isEmpty, "\(other)")
        }

        // The account counts more than what the settings of git have for the host. Without settings of its own, git
        // would ask the real keychain here.
        let settings = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).gitconfig")
        defer { try? FileManager.default.removeItem(at: settings) }
        let helper = #""!f() { echo username=other; echo password=other; }; f""#
        try Data("""
        [credential]
        helper = \(helper)
        [credential "https://github.com"]
        username = other
        helper = \(helper)
        """.utf8).write(to: settings)
        let git = try #require(GitProgram(path: "/opt/homebrew/bin:/usr/bin", environment: [
            "GIT_CONFIG_GLOBAL": settings.path, "GIT_CONFIG_NOSYSTEM": "1",
        ]))
        func password(_ access: [String: String], for host: String = "github.com", with name: String = "https") async throws -> String {
            let answer = try await git.run(
                ["credential", "fill"], in: NSTemporaryDirectory(), input: "protocol=\(name)\nhost=\(host)\n\n", with: access
            )
            return answer.split(separator: "\n").filter { $0.hasPrefix("username=") || $0.hasPrefix("password=") }
                .joined(separator: " ")
        }
        #expect(try await password(access) == "username=octo password=s3cret")
        #expect(try await password([:]) == "username=other password=other")
        // A repository can have parts anywhere, and only the server of the account may get its token.
        for host in ["evil.example", "github.com:8443", "github.com.evil.example"] {
            #expect(try await password(access, for: host) == "username=other password=other", "\(host)")
        }
        #expect(try await password(access, with: "http") == "username=other password=other")
    }
}
