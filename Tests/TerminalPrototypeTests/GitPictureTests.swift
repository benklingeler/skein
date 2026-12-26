import AppKit
import SwiftUI
import Testing
@testable import TerminalPrototype

/// Draws everything about git in light and dark, to look at:
/// WINDOW_PICTURES=<folder> scripts/test.sh --filter GitPictureTests
/// The repositories are real ones in a folder of their own. The hosts, people and projects are made up.
@Suite(.serialized, .onStage)
struct GitPictureTests: PictureSuite {
    @TaskLocal fileprivate static var stage: GitStage?

    private struct Theme {
        let name: String
        let appearance: NSAppearance?
    }

    private static let themes = [
        Theme(name: "light", appearance: NSAppearance(named: .aqua)),
        Theme(name: "dark", appearance: NSAppearance(named: .darkAqua)),
    ]

    private static let actions = GitPanelActions(
        open: { _ in }, openFolder: { _ in }, ask: { _ in }, menu: { NSMenu() }, sync: {}
    )

    /// Both themes at the same time, because nearly all of it is waiting.
    private func inBothThemes(_ draw: @escaping (Theme) async throws -> Void) async throws {
        let drawings = Self.themes.map { theme in Task { try await draw(theme) } }
        for drawing in drawings { try await drawing.value }
    }

    private func save(_ view: some View, _ name: String) async throws {
        try await inBothThemes { try await saveCard(view, in: $0.appearance, "git-\(name)-\($0.name)") }
    }

    // MARK: - Bar

    private func bar(_ place: String, on stage: GitStage) async throws -> GitBar {
        let focus = GitFocus(store: stage.store(in: place))
        while !focus.isKnown { try await Task.sleep(for: .milliseconds(20)) }
        await focus.repository?.refresh()
        return GitBar(focus: focus, actions: MainWindowController.barActions { nil })
    }

    @Test(.enabled(if: folder != nil))
    func theBarIsDrawn() async throws {
        let stage = try #require(Self.stage)
        _ = await (try await stage.repository(GitStage.lost)).fetch().value
        await (try await stage.repository(GitStage.reader)).askHost()
        try await stage.repository(GitStage.site).say(GitNotice(text: "Committed “Show the price in the cart”") {})
        let busy = try await stage.repository(GitStage.app)
        busy.run(.pulling) { _ in
            try await Task.sleep(for: .seconds(60))
            return nil
        }
        defer { busy.stop() }
        let places = [
            GitStage.shop, GitStage.app, GitStage.site, GitStage.booking, GitStage.tools, GitStage.wiki, GitStage.reader,
            GitStage.cat, GitStage.lost, "Code/clients/new", "",
        ]
        var bars: [GitBar] = []
        for place in places { bars.append(try await bar(place, on: stage)) }
        for width in [1180, 760, 480, 330] as [CGFloat] {
            let strips = VStack(spacing: 6) {
                ForEach(Array(bars.enumerated()), id: \.offset) { $0.element.frame(width: width, height: GitBar.height) }
            }
            try await save(strips.padding(6).background(Color.brandFrame), "bar-\(Int(width))")
        }
        let checks = HStack(spacing: 14) {
            ForEach([HostChecks.State.running, .waiting, .passed, .failed, .stopped], id: \.self) { state in
                HStack(spacing: 5) {
                    ChecksGlyph(state: state)
                    Text("Checks \(state.title)")
                }
            }
        }
        try await save(checks.font(.system(size: 12)).padding(12), "checks")
    }

    // MARK: - Panel

    private func save(
        _ model: GitPanelModel, as name: String, _ size: CGSize = CGSize(width: 400, height: 560), isAlone: Bool = false
    ) async throws {
        model.columns.detail = min(680, max(size.width - 401, 0))
        model.columns.isNarrow = model.hasDetail && size.width < 760
        if model.columns.isNarrow { model.columns.detail = size.width }
        await model.read()
        try await save(
            GitPanelView(model: model, actions: Self.actions, isAlone: isAlone).frame(width: size.width, height: size.height),
            "panel-\(name)"
        )
    }

    private static let wide = CGSize(width: 1081, height: 560)

    @Test(.enabled(if: folder != nil))
    func theChangesAreDrawn() async throws {
        let stage = try #require(Self.stage)
        let site = try await stage.repository(GitStage.site)
        site.draft = ""
        let changes = GitPanelModel(repository: site)
        try await save(changes, as: "changes")
        site.draft = "Show the price in the cart\n\nThe sum was only on the last page, where many people left."
        changes.detail = .file("src/cart.ts")
        try await save(changes, as: "changes-file", Self.wide)
        try await save(changes, as: "changes-file-narrow", CGSize(width: 560, height: 480))
        changes.detail = nil
        try await save(changes, as: "changes-alone", isAlone: true)
        let sender = site.state.config.identity
        _ = await site.setIdentity(GitIdentity(name: "Ada", email: "ada.example.from.the.harbor@booking.lake.example")).value
        changes.toggle(changes.choices[1])
        try await save(changes, as: "changes-part")
        _ = await site.setIdentity(GitIdentity(name: "", email: "")).value
        try await save(changes, as: "changes-first")
        _ = await site.setIdentity(sender).value
        changes.toggleAll()

        try await save(GitPanelModel(repository: stage.repository(GitStage.shop)), as: "clean")
        let tools = GitPanelModel(repository: try await stage.repository(GitStage.tools))
        try await save(tools, as: "conflict")
        tools.detail = .file("deploy.sh")
        try await save(tools, as: "conflict-file", Self.wide)
        try await save(GitPanelModel(repository: stage.repository(GitStage.wiki)), as: "local")
        let lost = try await stage.repository(GitStage.lost)
        _ = await lost.fetch().value
        try await save(GitPanelModel(repository: lost), as: "trouble")
    }

    @Test(.enabled(if: folder != nil))
    func theOtherPagesAreDrawn() async throws {
        let stage = try #require(Self.stage)
        let site = try await stage.repository(GitStage.site)
        let branches = GitPanelModel(repository: site, page: .branches)
        try await save(branches, as: "branches")
        branches.naming = .commits
        try await save(branches, as: "branches-name")

        let history = GitPanelModel(repository: site, page: .history)
        try await save(history, as: "history")
        history.detail = history.commits?.first.map(GitPanelModel.Detail.commit)
        try await save(history, as: "history-commit", Self.wide)

        let cat = GitPanelModel(repository: try await stage.repository(GitStage.cat), page: .request)
        try await save(cat, as: "request")
        let booking = GitPanelModel(repository: try await stage.repository(GitStage.booking), page: .request)
        try await save(booking, as: "request-long")
    }

    // MARK: - Forms

    /// The sheet as it hangs on a window.
    private func save(sheet view: some View, _ name: String) async throws {
        try await inBothThemes { theme in
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 700, height: 600), styleMask: [.titled],
                backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = theme.appearance
            try showBehindDesktop(window)
            defer { window.close() }
            Sheet.open(over: window) { _ in view }
            try await save(window, "git-\(name)-\(theme.name)")
        }
    }

    @Test(.enabled(if: folder != nil))
    func theFormsForANewRepositoryAreDrawn() async throws {
        let stage = try #require(Self.stage)
        let service = stage.sandbox.service
        func form(_ creation: RepositoryCreation) -> CreateRepositoryView {
            CreateRepositoryView(creation: creation, finish: { _ in }, close: {})
        }
        let beside = RepositoryCreation(.nothing, in: stage.path("Code/clients/acme"), service: service)
        beside.name = "Gift Cards"
        try await save(sheet: form(beside), "create")
        try await save(PlacePicker(creation: beside) {}, "create-places")

        let client = RepositoryCreation(.nothing, in: stage.path("Code/clients/nova"), service: service)
        client.name = "website"
        try await save(sheet: form(client), "create-group")
        let folder = RepositoryCreation(.folder, in: stage.path("Code/clients/new"), service: service)
        try await save(sheet: form(folder), "create-folder")
        let publishing = RepositoryCreation(publishing: try await stage.repository(GitStage.wiki))
        try await save(sheet: form(publishing), "create-publish")
        let taken = RepositoryCreation(.nothing, in: stage.path("Code/clients/acme"), service: service)
        taken.name = "shop"
        try await save(sheet: form(taken), "create-taken")

        await beside.look()
        await beside.run()?.value
        try await save(sheet: form(beside), "create-failed")
        beside.goBack()
        try await save(sheet: form(beside), "create-back")
        try FileManager.default.removeItem(atPath: beside.root)
        await service.list.update()
    }

    @Test(.enabled(if: folder != nil))
    func theFormForACloneIsDrawn() async throws {
        let stage = try #require(Self.stage)
        let service = stage.sandbox.service
        func view(_ clone: RepositoryClone) -> CloneRepositoryView {
            CloneRepositoryView(cloning: clone, finish: { _ in }, close: {})
        }
        let all = RepositoryClone(in: stage.path("Code"), service: service)
        try await save(sheet: view(all), "clone")
        all.selection = all.offers.first { $0.repository.path.hasSuffix("warehouse") }?.id
        try await save(sheet: view(all), "clone-chosen")
        let typed = RepositoryClone(in: stage.path("Code"), service: service)
        typed.text = "https://github.com/octo/telescope.git"
        try await save(sheet: view(typed), "clone-address")
        let alone = RepositoryClone(in: stage.path("Code"), service: stage.emptyService())
        try await save(sheet: view(alone), "clone-no-account")
    }

    // MARK: - Windows

    private func show(_ window: NSWindow, _ size: NSSize, in theme: Theme) {
        window.setFrameAutosaveName("")
        window.appearance = theme.appearance
        window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        window.setContentSize(size)
        window.orderBack(nil)
    }

    @Test(.enabled(if: folder != nil))
    func theRepositoriesAreDrawn() async throws {
        let stage = try #require(Self.stage)
        _ = await (try await stage.repository(GitStage.lost)).fetch().value
        try await inBothThemes { theme in
            let controller = RepositoriesWindowController(service: stage.sandbox.service) { nil }
            let window = try #require(controller.window)
            show(window, NSSize(width: 820, height: 560), in: theme)
            defer { window.orderOut(nil) }
            controller.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
            try await Task.sleep(for: .seconds(2))
            try await save(window, "git-repositories-\(theme.name)")
            window.setContentSize(NSSize(width: 700, height: 380))
            try await save(window, "git-repositories-narrow-\(theme.name)")
        }
        let actions = RepositoriesView.Actions(
            open: { _ in }, openTab: { _ in }, publish: { _ in }, create: {}, clone: {}, chooseFolder: {}, installGit: {},
            ask: { _ in }
        )
        func view(_ model: RepositoriesModel) -> some View {
            RepositoriesView(model: model, actions: actions).frame(width: 820, height: 400)
        }
        let empty = RepositoriesModel(service: stage.emptyService())
        try await save(view(empty), "repositories-first")
        await empty.refresh()
        try await save(view(empty), "repositories-empty")
        let search = RepositoriesModel(service: stage.sandbox.service)
        search.text = "ac"
        search.selection = search.found.first?.id
        try await save(view(search), "repositories-search")
        search.text = ""
        search.filter = .trouble
        try await save(view(search), "repositories-trouble")
    }

    @Test(.enabled(if: folder != nil))
    func theSettingsForGitAreDrawn() async throws {
        let stage = try #require(Self.stage)
        let service = stage.sandbox.service
        func page(_ service: GitService) -> some View {
            GitPage(settings: service.settings, git: service).frame(width: 520, height: 640)
        }
        try await save(page(service), "settings-accounts")
        await service.accounts.search(ssh: service.ssh)
        try await save(page(service), "settings-found")
        try await save(page(stage.emptyService()), "settings-none")
        let editors: [(String, AccountEditor.Subject)] = [("new", .new), ("known", .known(service.accounts.accounts[0]))]
        for (name, subject) in editors {
            try await save(sheet: AccountEditor(subject: subject, git: service) {}, "account-\(name)")
        }
    }

    @Test(.enabled(if: folder != nil))
    func theWindowWithTheBarIsDrawn() async throws {
        let stage = try #require(Self.stage)
        for theme in Self.themes {
            let store = stage.store(in: GitStage.site)
            store.addTab()
            let controller = MainWindowController(store: store)
            let window = try #require(controller.window)
            show(window, NSSize(width: 1180, height: 760), in: theme)
            defer { window.orderOut(nil) }
            try await Task.sleep(for: .seconds(2))
            await controller.gitFocus.repository?.refresh()
            try await save(window, "git-window-\(theme.name)")
            controller.openGitPanel(.changes)
            try await Task.sleep(for: .seconds(1))
            try await save(window, "git-window-panel-\(theme.name)")
            controller.gitPanel.close()
            store.services.settings.showsStatusBar = false
            try await save(window, "git-window-without-bar-\(theme.name)")
            store.services.settings.showsStatusBar = true
            controller.quickSearch.show(
                .repositories(stage.sandbox.service.list) { _ in } clone: {}, over: window
            )
            try await save(window, "git-search-\(theme.name)")
            controller.quickSearch.close()
        }
    }
}

/// Builds the repositories once for all pictures.
private struct StageTrait: SuiteTrait, TestScoping {
    @MainActor func provideScope(
        for _: Test, testCase _: Test.Case?, performing draw: @concurrent @Sendable () async throws -> Void
    ) async throws {
        guard GitPictureTests.folder != nil else { return try await draw() }
        let stage = try await GitStage()
        defer { stage.leave() }
        try await GitPictureTests.$stage.withValue(stage) { try await draw() }
    }
}

private extension Trait where Self == StageTrait {
    static var onStage: Self { Self() }
}

/// Repositories in every state that the app tells apart, in the home folder of someone who does not exist.
private final class GitStage {
    static let shop = "Code/clients/acme/shop"
    static let app = "Code/clients/acme/app"
    static let site = "Code/clients/lake/site"
    static let booking = "Code/clients/lake/booking-system-for-the-harbor"
    static let tools = "Code/internal/tools"
    static let wiki = "Code/internal/wiki"
    static let lost = "Code/internal/reports"
    static let reader = "Code/private/octo/reader"
    static let cat = "Code/private/octo/cat"

    let sandbox: GitSandbox
    private let home: String
    private let usualHomes = ["HOME", "CFFIXED_USER_HOME"].map { ($0, ProcessInfo.processInfo.environment[$0]) }
    private let github: FakeHost
    private static let team = "agency/teams/web"

    init() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let (gitlab, github) = (Self.gitlab(), Self.github())
        weak var service: GitService?
        let accounts = AccountStore(
            vault: MemoryVault(),
            transport: { request in
                try await (request.url?.host() == "api.github.com" ? github : gitlab).transport(request)
            },
            tools: { service?.tools ?? AccountTools(path: "", environment: [:]) }
        )
        sandbox = try GitSandbox(
            accounts: accounts,
            ssh: "Host gitlab.com-work\n  HostName gitlab.com\nHost gitlab.com-home\n  HostName gitlab.com\n",
            tools: ["ssh": """
            for name; do :; done
            case $name in
                ssh://git@gitlab.com-work) echo "Welcome to GitLab, @ada.at.work!";;
                ssh://git@gitlab.com-home) echo "Welcome to GitLab, @ada!";;
                *) exit 255;;
            esac
            """]
        )
        service = sandbox.service
        self.github = github
        home = sandbox.path("home")
        for (name, _) in usualHomes { setenv(name, home, 1) }
        sandbox.service.settings.projectFolders = [path("Code")]
        try await build()
        await sandbox.service.list.update()
        try await accounts.connect(HostAccount(
            kind: .gitlab, host: "gitlab.com", username: "", keeper: .keychain, sshHost: "gitlab.com",
            identity: GitIdentity(name: "Ada Example", email: "ada@agency.example")
        ), token: "one")
        try await accounts.connect(HostAccount(kind: .github, host: "github.com", username: "", keeper: .keychain), token: "two")
    }

    func leave() {
        for (name, home) in usualHomes {
            if let home { setenv(name, home, 1) } else { unsetenv(name) }
        }
    }

    func path(_ place: String) -> String { place.isEmpty ? home : home + "/" + place }

    func repository(_ place: String) async throws -> GitRepository {
        let repository = sandbox.service.repository(try #require(GitFolder(root: path(place))))
        await repository.refresh()
        return repository
    }

    /// Someone who has neither repositories nor accounts.
    func emptyService() -> GitService {
        let settings = AppSettings()
        settings.projectFolders = [path("Empty")]
        return GitService(settings: settings, environment: ["PATH": sandbox.path("bin") + ":/opt/homebrew/bin:/usr/bin:/bin"])
    }

    /// A window with one workspace in a folder.
    func store(in place: String) -> WorkspaceStore {
        let store = WorkspaceStore(
            file: sandbox.folder.appending(path: "\(UUID().uuidString).json"),
            services: ShellServices(settings: sandbox.service.settings, git: sandbox.service)
        ) { _, directory, _ in TerminalSession(directory: directory, environment: [:]) }
        store.active.folder = path(place)
        return store
    }

    // MARK: - Repositories

    private func clone(_ place: String, from path: String, on host: String = "gitlab.com") async throws {
        try await sandbox.host(path, on: host)
        try await sandbox.clone(path, on: host, to: "home/" + place)
    }

    private func write(_ files: [String: String], in place: String) throws {
        for (file, text) in files { try sandbox.write(text, to: "home/\(place)/\(file)") }
    }

    private func commit(_ message: String, _ files: [String: String], in place: String) async throws {
        try write(files, in: place)
        try await sandbox.commit(message, in: "home/" + place)
    }

    /// Someone else pushes to the main branch.
    private func others(_ messages: [String], to path: String, file: String = "news.md") async throws {
        let place = "others-\(UUID().uuidString)"
        try await sandbox.clone(path, to: place)
        for (index, message) in messages.enumerated() {
            try sandbox.write("\(message)\n", to: "\(place)/\(index)-\(file)")
            try await sandbox.commit(message, in: place)
        }
        try await sandbox.git("push", "--quiet", in: place)
    }

    private func git(_ arguments: String..., in place: String) async throws {
        for line in arguments {
            let words = line.split(separator: " ").map(String.init)
            switch words.count {
            case 1: try await sandbox.git(words[0], in: "home/" + place)
            case 2: try await sandbox.git(words[0], words[1], in: "home/" + place)
            case 3: try await sandbox.git(words[0], words[1], words[2], in: "home/" + place)
            default: try await sandbox.git(words[0], words[1], words[2], words[3], in: "home/" + place)
            }
        }
    }

    private func build() async throws {
        let team = Self.team
        try await clone(Self.shop, from: "\(team)/clients/acme/shop")
        try await clone(Self.app, from: "\(team)/clients/acme/app")
        try await others(["Add the start page", "Sign in with a link", "Show orders", "Fix the date"], to: "\(team)/clients/acme/app")
        try await git("fetch", in: Self.app)

        try await clone(Self.site, from: "\(team)/clients/lake/site")
        let cart = (1...24).map { "export const line\($0) = price(items[\($0)])" }.joined(separator: "\n")
        try await commit("Set up the cart", [
            "src/cart.ts": cart + "\n", "src/pages/checkout/summary.ts": "export {}\n", "assets/old-logo.svg": "<svg/>\n",
        ], in: Self.site)
        try await git("push", in: Self.site)
        try await git("branch fix/price-on-phones", "branch old/redesign-of-the-whole-start-page-with-a-long-name", in: Self.site)
        try await git("push origin fix/price-on-phones:feature/newsletter", in: Self.site)
        try await commit("Round prices to two digits", ["src/price.ts": "export const price = (item) => item.price.toFixed(2)\n"], in: Self.site)
        try await commit("Explain the discount\n\nPeople asked why the sum is lower than the prices.", [
            "docs/discount.md": "# Discount\n\nFrom the third article on.\n",
        ], in: Self.site)
        try write(["notes.txt": "x\n"], in: Self.site)
        try await git("stash push --include-untracked", in: Self.site)
        try write([
            "src/cart.ts": cart.replacing("line7 = price(items[7])", with: "line7 = price(items[7], discount)")
                .replacing("export const line15 = price(items[15])\n", with: "") + "\nexport const sum = total(items)\n",
            "src/pages/checkout/summary.ts": "export const summary = sum\n", "src/pages/checkout/voucher.ts": "export {}\n",
            ".env.local": "KEY=1\n",
        ], in: Self.site)
        try FileManager.default.removeItem(atPath: path(Self.site + "/assets/old-logo.svg"))

        try await clone(Self.booking, from: "\(team)/clients/lake/booking-system-for-the-harbor")
        try await git("switch --create feature/calendar-with-free-berths-for-every-week", in: Self.booking)
        try await commit("Draw the calendar", ["calendar.ts": "export {}\n"], in: Self.booking)
        try await git("push --set-upstream origin HEAD", in: Self.booking)
        try await commit("Show free berths", ["berths.ts": "export {}\n"], in: Self.booking)
        try await git("reset --hard HEAD~1", in: Self.booking)
        try await commit("Show the week", ["week.ts": "export {}\n"], in: Self.booking)
        try await git("commit --amend --message Weeks", "push --force", in: Self.booking)
        try await git("reset --hard HEAD~1", in: Self.booking)
        try await commit("Color the weekend", ["weekend.ts": "export {}\n"], in: Self.booking)

        try await clone(Self.tools, from: "\(team)/internal/tools")
        try await commit("Deploy script", ["deploy.sh": "#!/bin/sh\necho start\nrun\n"], in: Self.tools)
        try await git("push", "switch --create faster", in: Self.tools)
        try await commit("Deploy in parallel", ["deploy.sh": "#!/bin/sh\necho start\nrun --parallel\n"], in: Self.tools)
        try await git("switch main", in: Self.tools)
        try await commit("Deploy with a log", ["deploy.sh": "#!/bin/sh\necho start\nrun --log deploy.log\n", "log.md": "x\n"], in: Self.tools)
        do { try await git("merge faster", in: Self.tools) } catch {}

        try write(["README.md": "# Wiki\n"], in: Self.wiki)
        try await git("init", in: Self.wiki)
        try await sandbox.commit("First pages", in: "home/" + Self.wiki)

        try await clone(Self.lost, from: "\(team)/internal/reports")
        try FileManager.default.removeItem(at: sandbox.folder.appending(path: "hosts/gitlab.com/\(team)/internal/reports.git"))

        for place in [Self.reader, Self.cat] {
            try await clone(place, from: "octo/\(place.folderName)", on: "github.com")
            try await git("switch --create \(place == Self.cat ? "longer-naps" : "dark-mode")", in: place)
            try await commit("Follow the appearance of the system", ["theme.css": ":root {}\n"], in: place)
            try await git("push --set-upstream origin HEAD", in: place)
            let commit = try await sandbox.git("rev-parse", "HEAD", in: "home/" + place)
            github["GET repos/octo/\(place.folderName)/commits/\(commit)/check-runs"] = .init(
                200, #"{"check_runs": [{"status": "completed", "conclusion": "success"}]}"#
            )
        }
        try write([
            "index.html": "<h1>New</h1>\n", "package.json": "{}\n", "node_modules/left/index.js": "x\n", "dist/index.js": "x\n",
            ".env": "KEY=1\n",
        ], in: "Code/clients/new")
        try write(["readme.txt": "Nothing here\n"], in: "Empty")
        try FileManager.default.createDirectory(atPath: path("Code/clients/nova"), withIntermediateDirectories: true)
    }

    // MARK: - Hosts

    private static func gitlab() -> FakeHost {
        let host = FakeHost.gitlab([
            ("agency", "Agency"), (team, "Web"), ("agency/teams", "Teams"), ("\(team)/clients", "Clients"),
            ("\(team)/clients/acme", "ACME Industries"), ("\(team)/clients/lake", "Lake"), ("\(team)/internal", "Internal"),
            ("agency/teams/data", "Data"), ("playground", "Playground"),
        ], closed: ["agency"])
        let projects = ["clients/acme/shop", "clients/acme/app", "clients/acme/warehouse", "clients/lake/site", "internal/fonts"]
            .enumerated().map { index, path in
                """
                {"path_with_namespace": "\(team)/\(path)", "web_url": "https://gitlab.com/\(team)/\(path)",
                 "last_activity_at": "\(Date.now.addingTimeInterval(-9000 * Double(index * index + 1)).ISO8601Format())"}
                """
            }
        host["GET projects?membership=true"] = .init(200, "[\(projects.joined(separator: ","))]")
        host["GET projects/agency%2Fteams%2Fweb%2Fclients%2Facme%2Fshop"]
            = #"{"path_with_namespace": "x/shop", "default_branch": "main"}"#
        host["POST projects"] = .init(403, #"{"message": "403 Forbidden"}"#)
        return host
    }

    private static func github() -> FakeHost {
        let host = FakeHost([
            "GET user": .init(200, #"{"id": 7, "login": "octo", "name": "Octo Cat"}"#, ["X-OAuth-Scopes": "gist, read:org"]),
            "GET user/memberships/orgs": #"[{"role": "admin", "organization": {"login": "zoo"}}]"#,
            "GET orgs/zoo": #"{"login": "zoo", "name": "The Zoo"}"#,
            "GET user/repos?page=1": .init(200, "[" + ["reader", "cat", "telescope"].map { name in
                #"{"full_name": "octo/\#(name)", "private": false, "pushed_at": "2026-05-01T10:00:00Z", "default_branch": "main"}"#
            }.joined(separator: ",") + "]"),
        ])
        for name in ["reader", "cat"] {
            host["GET repos/octo/\(name)"] = .init(200, #"{"full_name": "octo/\#(name)", "default_branch": "main"}"#)
            host["GET repos/octo/\(name)/pulls"] = .init(200, name == "cat" ? "[]" : """
            [{"number": 41, "title": "Dark mode", "state": "open", "html_url": "https://github.com/octo/reader/pull/41",
              "base": {"ref": "main"}}]
            """)
        }
        return host
    }
}
