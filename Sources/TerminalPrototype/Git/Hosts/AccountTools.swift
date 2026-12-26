import Foundation
import SkeinLink

/// The command line tools of GitHub and GitLab, and ssh. They know accounts that the user already signed in to.
nonisolated struct AccountTools: Sendable {
    /// Where the programs are looked for, and nowhere else.
    let path: String
    let environment: [String: String]

    init(path: String, environment: [String: String]) {
        self.path = path
        self.environment = CommandAssistant.cleaned(environment).merging([
            "PATH": path, "NO_COLOR": "1", "GH_PROMPT_DISABLED": "1", "NO_PROMPT": "1", "SSH_ASKPASS": "/usr/bin/false",
            "SSH_ASKPASS_REQUIRE": "force",
        ]) { $1 }
    }

    private func run(_ name: String, _ arguments: [String], timeout: Duration = .seconds(15)) async -> LocalCommand.Result? {
        guard let program = LocalCommand.find(name, in: path) else { return nil }
        return try? await LocalCommand.run(program, arguments, environment: environment, timeout: timeout)
    }

    /// The token of an account that one of the tools keeps.
    func token(for account: HostAccount) async -> String? {
        switch account.keeper {
        case .gh:
            return await answer("gh", ["auth", "token", "--hostname", account.host, "--user", account.username])
        case .glab:
            // The token from a sign-in in the browser runs out after two hours. Glab only gets a new one when it asks
            // the host for something itself.
            if await answer("glab", ["config", "get", "is_oauth2", "--host", account.host]) == "true" {
                _ = await run("glab", ["auth", "status", "--hostname", account.host])
            }
            return await answer("glab", ["config", "get", "token", "--host", account.host])
        case .keychain, .none:
            return nil
        }
    }

    private func answer(_ name: String, _ arguments: [String]) async -> String? {
        guard let result = await run(name, arguments), result.status == 0 else { return nil }
        let text = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    // MARK: - Search

    /// Every account that can sign in from this Mac without another step.
    func findAccounts(ssh: SSHConfig) async -> [HostAccount] {
        async let github = accounts(of: "gh", kind: .github, keeper: .gh)
        // Without this, glab only tells about one of its hosts. Older ones do not know it.
        async let gitlab = accounts(of: "glab", with: ["--all"], kind: .gitlab, keeper: .glab)
        var found = await github + gitlab
        if !found.contains(where: { $0.kind == .gitlab }) { found += await accounts(of: "glab", kind: .gitlab, keeper: .glab) }
        let hosts = Set(found.map(\.hostName)).union(["github.com", "gitlab.com"]).sorted()
        // Names from the settings of ssh come first, because someone chose them for one account.
        let names = hosts.flatMap { host in (ssh.names(of: host) + [host]).map { (host, $0) } }
        let keys = await withTaskGroup(of: (Int, HostAccount?).self) { group in
            for (index, (host, name)) in names.enumerated() {
                let known = found.first { $0.hostName == host }
                group.addTask { (index, await account(host: known?.host ?? host, kind: known?.kind, sshHost: name)) }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        for key in keys.sorted(by: { $0.0 < $1.0 }).compactMap(\.1) {
            if let index = found.firstIndex(where: key.isSame) {
                found[index].sshHost = found[index].sshHost ?? key.sshHost
            } else {
                found.append(key)
            }
        }
        return found
    }

    private func accounts(
        of tool: String, with more: [String] = [], kind: HostKind, keeper: HostAccount.TokenKeeper
    ) async -> [HostAccount] {
        guard let result = await run(tool, ["auth", "status"] + more) else { return [] }
        return Self.accounts(in: result.output + "\n" + result.errors, kind: kind, keeper: keeper)
    }

    /// Both tools say it in nearly the same words: "Logged in to github.com account octocat (keyring)" and
    /// "Logged in to gitlab.com as tanuki (/Users/…/config.yml)".
    static func accounts(in text: String, kind: HostKind, keeper: HostAccount.TokenKeeper) -> [HostAccount] {
        text.withoutEscapes.matches(of: /Logged in to (\S+) (?:account|as) (\S+)/).map { match in
            HostAccount(kind: kind, host: match.1.lowercased(), username: String(match.2), keeper: keeper)
        }
        .reduce(into: []) { accounts, account in
            if !accounts.contains(where: account.isSame) { accounts.append(account) }
        }
    }

    /// Asks a host whose key a name stands for. Nil if it accepts none, or if this Mac never connected to it.
    func account(host: String, kind: HostKind? = nil, sshHost: String) async -> HostAccount? {
        guard let result = await run("ssh", [
            "-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=6", "-o", "StrictHostKeyChecking=yes", "ssh://git@\(sshHost)",
        ]) else { return nil }
        return Self.username(in: result.output + "\n" + result.errors).map { username, greeting in
            HostAccount(kind: kind ?? greeting, host: host, username: username, keeper: .none, sshHost: sshHost)
        }
    }

    /// Reads "Hi octocat! You've successfully authenticated, …" and "Welcome to GitLab, @tanuki!". A key that only
    /// belongs to one repository is greeted with the path of the repository, and stands for no account.
    static func username(in greeting: String) -> (username: String, kind: HostKind)? {
        if let match = greeting.firstMatch(of: /Hi ([A-Za-z0-9-_]+)! You've successfully authenticated/) {
            return (String(match.1), .github)
        }
        return greeting.firstMatch(of: /Welcome to GitLab, @([^\s!]+)!/).map { (String($0.1), .gitlab) }
    }
}
