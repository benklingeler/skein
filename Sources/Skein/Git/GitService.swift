import Foundation
import Observation

/// Git for all windows: the program, the repositories that are open, and the accounts they belong to.
@Observable
final class GitService {
    let settings: AppSettings
    let accounts: AccountStore
    let list: RepositoryList
    /// Nil as long as this Mac has no git.
    private(set) var program: GitProgram?
    /// The names for other computers in the settings of ssh.
    private(set) var ssh = SSHConfig()

    /// Opens the settings of the accounts, the window with all repositories, and the question for the name of a new
    /// branch.
    @ObservationIgnored var onAccounts: () -> Void = {}
    @ObservationIgnored var onRepositories: () -> Void = {}
    @ObservationIgnored var onNewBranch: (GitRepository) -> Void = { _ in }
    /// Shows a page of a host in the browser.
    @ObservationIgnored var openPage: (URL) -> Void = { _ in }
    /// Returns where the file is now.
    @ObservationIgnored var trash: (URL) throws -> URL? = { file in
        var place: NSURL?
        try FileManager.default.trashItem(at: file, resultingItemURL: &place)
        return place as URL?
    }

    @ObservationIgnored private var environment: [String: String]
    @ObservationIgnored private let loadSSH: () -> SSHConfig
    @ObservationIgnored private var repositories: [String: GitRepository] = [:]
    /// What each window shows. Only these are watched.
    @ObservationIgnored private var shown: [ObjectIdentifier: GitRepository] = [:]
    @ObservationIgnored private var watchers: [String: FolderWatcher] = [:]
    @ObservationIgnored private var clock: Task<Void, Never>?

    init(
        settings: AppSettings = AppSettings(), accounts: AccountStore = AccountStore(),
        environment: [String: String] = ProcessInfo.processInfo.environment,
        ssh: @escaping () -> SSHConfig = { SSHConfig() }
    ) {
        self.settings = settings
        self.accounts = accounts
        self.environment = environment
        loadSSH = ssh
        list = RepositoryList(settings: settings)
        self.ssh = ssh()
        list.service = self
        findProgram()
    }

    /// A shell started and told where it finds programs and the agent with the SSH keys. The app itself starts
    /// without what the user has set there.
    func shellStarted(path: String, keys: String?) {
        let old = environment
        environment["PATH"] = path
        if let keys, !keys.isEmpty { environment["SSH_AUTH_SOCK"] = keys }
        if environment != old || program == nil { findProgram() }
    }

    func findProgram() {
        program = GitProgram(path: environment["PATH"] ?? "/usr/bin:/bin", environment: environment)
    }

    /// Until the first shell says where programs are, they are looked for in the usual folders.
    var tools: AccountTools {
        AccountTools(
            path: [environment["PATH"], "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"].compactMap(\.self).joined(separator: ":"),
            environment: environment
        )
    }

    // MARK: - Repositories

    /// The repository around a folder, or nil.
    func repository(around folder: String) async -> GitRepository? {
        await Self.find(folder).map(repository)
    }

    @concurrent
    private static func find(_ folder: String) async -> GitFolder? { GitFolder.find(around: folder) }

    func repository(_ folder: GitFolder) -> GitRepository {
        if let known = repositories[folder.root], known.folder == folder { return known }
        let new = GitRepository(folder: folder, service: self)
        repositories[folder.root] = new
        return new
    }

    func pages(of address: RemoteAddress) -> HostPages? {
        let account = accounts.accounts.first { $0.has(address, ssh: ssh) }
        return HostPages(address, ssh: ssh, kind: account?.kind, port: account?.port)
    }

    /// What lets git sign in over HTTPS as an account. SSH has its keys.
    func access(to address: RemoteAddress, as account: HostAccount?) async -> [String: String] {
        guard address.access == .web, let account, let token = await accounts.token(for: account) else { return [:] }
        // GitLab takes any name with a token of a person, and only this one with the token of an app.
        let username = account.kind == .gitlab ? "oauth2" : account.username
        return GitShell.access(to: account.host, username: username, token: token)
    }

    /// Notes in a repository which account it belongs to, if it would lead to another one. This is a setting of git
    /// itself, so commands in the terminal follow it too.
    func remember(_ account: HostAccount, for address: RemoteAddress, with git: GitShell) async throws {
        guard address.access == .web else { return }
        let setting = GitConfig.username(at: account.host)
        let known = await git.answer("config", setting)?.trimmingCharacters(in: .newlines)
        guard accounts.account(for: address, ssh: ssh, named: known)?.id != account.id else { return }
        try await git("config", setting, account.username)
    }

    // MARK: - Watching

    /// A window shows another repository, or none.
    func show(_ repository: GitRepository?, in window: AnyObject) {
        let window = ObjectIdentifier(window)
        guard shown[window] !== repository else { return }
        shown[window] = repository
        let visible = Dictionary(shown.values.map { ($0.id, $0) }) { first, _ in first }
        for id in watchers.keys where visible[id] == nil { watchers[id] = nil }
        for (id, repository) in visible where watchers[id] == nil { watchers[id] = watcher(of: repository) }
        if ssh == SSHConfig() { ssh = loadSSH() }
        if let repository { look(at: repository) }
        if visible.isEmpty {
            clock?.cancel()
            clock = nil
        } else if clock == nil {
            clock = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(15))
                    await self?.tick()
                }
            }
        }
    }

    private func watcher(of repository: GitRepository) -> FolderWatcher {
        let folder = repository.folder
        return FolderWatcher(Array(Set([folder.root, folder.git, folder.common]))) { [weak repository] paths in
            if paths.contains(where: { Self.matters($0, in: folder) }) { repository?.refreshSoon() }
        }
    }

    /// Git writes much that changes nothing of what the app shows.
    static func matters(_ path: String, in folder: GitFolder) -> Bool {
        for git in [folder.git, folder.common] where path.hasPrefix(git + "/") {
            let inside = path.dropFirst(git.count + 1)
            return !["objects/", "logs/", "lfs/", "hooks/", "info/", "fsmonitor--daemon/"].contains { inside.hasPrefix($0) }
        }
        return true
    }

    /// Someone looks at the repository now, so what is old gets asked again.
    func look(at repository: GitRepository) {
        ssh = loadSSH()
        Task {
            await repository.refresh()
            await update(repository, isLooking: true)
        }
    }

    private func tick() async {
        for repository in Set(shown.values.map(\.id)).compactMap({ repositories[$0] }) {
            await update(repository, isLooking: false)
        }
    }

    private func update(_ repository: GitRepository, isLooking: Bool) async {
        if let pause = settings.fetchPause.duration, repository.needsFetch(after: pause) { await repository.fetchQuietly() }
        let pause: TimeInterval = repository.checks?.state == .running ? 12 : isLooking ? 30 : 180
        if repository.lastQuestion.map({ -$0.timeIntervalSinceNow > pause }) ?? true { await repository.askHost() }
    }
}

extension Task where Success == Bool, Failure == Never {
    /// Goes on with something else, if this worked.
    func then(_ next: @escaping @MainActor () -> Task<Bool, Never>?) -> Task<Bool, Never> {
        Task<Bool, Never> { @MainActor in
            guard await value else { return false }
            return await next()?.value ?? true
        }
    }
}
