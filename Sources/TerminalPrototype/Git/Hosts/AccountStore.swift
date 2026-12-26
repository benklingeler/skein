import Foundation
import Observation

/// The accounts on GitHub and GitLab that the user connected.
@Observable
final class AccountStore {
    private(set) var accounts: [HostAccount] = []
    /// The accounts whose token no longer works.
    private(set) var signedOut: Set<HostAccount.ID> = []
    /// Accounts that this Mac can sign in to and that are not connected yet. Nil before the first search.
    private(set) var found: [HostAccount]?
    private(set) var isSearching = false

    /// What a token could do when it was asked last, for the settings.
    private(set) var users: [HostAccount.ID: HostUser] = [:]
    @ObservationIgnored private var places: [HostAccount.ID: (list: [HostPlace], date: Date)] = [:]
    @ObservationIgnored private var tokens: [HostAccount.ID: (text: String, date: Date)] = [:]
    @ObservationIgnored private var readings: [HostAccount.ID: Task<String?, Never>] = [:]
    /// How long an answer counts that can change elsewhere. A token that glab just renewed is good for five minutes at
    /// least.
    private static let freshness: TimeInterval = 240
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private let vault: any TokenVault
    @ObservationIgnored private let transport: HostAPI.Transport
    @ObservationIgnored private let tools: () -> AccountTools

    init(
        file: URL? = nil, vault: any TokenVault = MemoryVault(), transport: @escaping HostAPI.Transport = HostAPI.live,
        tools: @escaping () -> AccountTools = { AccountTools(path: "", environment: [:]) }
    ) {
        self.file = file
        self.vault = vault
        self.transport = transport
        self.tools = tools
        accounts = file.flatMap { SavedFile.read([HostAccount].self, from: $0) } ?? []
    }

    // MARK: - Questions

    /// Asks the host of an account. A token that no longer works is noted, so that the settings can show it.
    func ask<Answer: Sendable>(
        _ account: HostAccount, _ question: @Sendable (any HostClient) async throws -> Answer
    ) async throws -> Answer {
        do {
            let answer = try await question(client(for: account))
            signedOut.remove(account.id)
            return answer
        } catch HostFailure.signedOut {
            // The tools of the hosts get new tokens on their own.
            let old = tokens.removeValue(forKey: account.id)?.text
            if let client = try? await client(for: account), tokens[account.id]?.text != old,
               let answer = try? await question(client) {
                signedOut.remove(account.id)
                return answer
            }
            if accounts.contains(where: { $0.id == account.id }) { signedOut.insert(account.id) }
            throw HostFailure.signedOut
        }
    }

    /// Asks with the token that the account has, unless another one is given.
    private func client(for account: HostAccount, token: String? = nil) async throws -> any HostClient {
        var token = token
        if token == nil { token = await self.token(for: account) }
        guard let token, let client = account.client(token: token, transport: transport) else { throw HostFailure.signedOut }
        return client
    }

    /// The token of an account, for git too, which signs in with it over HTTPS. The tools of the hosts can have a new
    /// one at any time.
    func token(for account: HostAccount) async -> String? {
        if let known = tokens[account.id], account.keeper == .keychain || Self.isFresh(known.date) { return known.text }
        // Several repositories can need it at the same time, and the keychain would ask the user for each of them.
        if let reading = readings[account.id] { return await reading.value }
        let reading = Task {
            switch account.keeper {
            case .keychain: await Self.read(account, from: vault)
            case .gh, .glab: await tools().token(for: account)
            case .none: nil as String?
            }
        }
        readings[account.id] = reading
        let token = await reading.value
        (readings[account.id], tokens[account.id]) = (nil, token.map { ($0, .now) })
        return token
    }

    private static func isFresh(_ date: Date) -> Bool { -date.timeIntervalSinceNow < freshness }

    /// The keychain can ask the user for permission, and waits for the answer.
    @concurrent
    private static func read(_ account: HostAccount, from vault: any TokenVault) async -> String? {
        vault.token(for: account)
    }

    /// Where an account can have repositories. The answer is kept for a few minutes only, because others add groups too.
    func places(of account: HostAccount, isFresh: Bool = false) async throws -> [HostPlace] {
        if !isFresh, let known = places[account.id], Self.isFresh(known.date) { return known.list }
        let found = try await ask(account) { try await $0.places() }
        places[account.id] = (found, .now)
        if var account = accounts.first(where: { $0.id == account.id }), account.owners != Self.owners(in: found) {
            account.owners = Self.owners(in: found)
            update(account)
        }
        return found
    }

    private static func owners(in places: [HostPlace]) -> [String] {
        Set(places.compactMap { $0.path.split(separator: "/").first.map(String.init) }).sorted()
    }

    // MARK: - Changes

    /// The token that was given belongs to someone else.
    struct WrongAccount: Error, Equatable {
        let username: String
    }

    /// Connects an account after its host accepted the token. A token that is given goes to the keychain. If it does
    /// not work, everything stays as it was.
    @discardableResult
    func connect(_ account: HostAccount, token: String? = nil) async throws -> HostAccount {
        var account = account
        if token != nil { account.keeper = .keychain }
        if account.hasToken {
            let (user, found) = try await look(at: account, with: token)
            if token != nil, !account.username.isEmpty, user.username.lowercased() != account.username.lowercased() {
                throw WrongAccount(username: user.username)
            }
            (account.username, account.name) = (user.username, user.name)
            // Connecting the same account again gives it the new token.
            if let known = accounts.first(where: account.isSame), known.id != account.id {
                tokens[known.id] = tokens.removeValue(forKey: account.id)
                account.id = known.id
                account.sshHost = account.sshHost ?? known.sshHost
                account.identity = account.identity ?? known.identity
            }
            if let token {
                try vault.keep(token, for: account)
                tokens[account.id] = (token, .now)
            }
            users[account.id] = user
            if let found { account.owners = Self.owners(in: found) }
            places[account.id] = found.map { ($0, .now) }
        }
        signedOut.remove(account.id)
        update(account)
        found?.removeAll(where: account.isSame)
        return account
    }

    /// Who a token belongs to, and where they can have repositories.
    private func look(at account: HostAccount, with token: String?) async throws -> (HostUser, [HostPlace]?) {
        do {
            let client = try await client(for: account, token: token)
            let user = try await client.user()
            let places = try? await client.places()
            try Task.checkCancellation()
            return (user, places)
        } catch {
            // The next try asks for the token again.
            if token == nil { tokens[account.id] = nil }
            throw error
        }
    }

    /// Puts an account in place of the one with the same id, or at the end.
    func update(_ account: HostAccount) {
        if let index = accounts.firstIndex(where: { $0.id == account.id || $0.isSame(as: account) }) {
            accounts[index] = account
        } else {
            accounts.append(account)
        }
        write()
    }

    func remove(_ account: HostAccount) {
        accounts.removeAll { $0.id == account.id }
        if account.keeper == .keychain { vault.forget(account) }
        (tokens[account.id], places[account.id], users[account.id]) = (nil, nil, nil)
        signedOut.remove(account.id)
        write()
        // It is still on this Mac, so it can be connected again.
        if account.keeper != .keychain { found?.append(account) }
    }

    private func write() {
        guard let file else { return }
        SavedFile.write(accounts, to: file)
    }

    // MARK: - Search

    /// Looks for accounts that this Mac can sign in to.
    func search(ssh: SSHConfig) async {
        guard !isSearching else { return }
        isSearching = true
        let all = await tools().findAccounts(ssh: ssh)
        found = all.filter { account in !accounts.contains(where: account.isSame) }
        // A key that belongs to a connected account completes it.
        for account in all where account.sshHost != nil {
            if var known = accounts.first(where: account.isSame), known.sshHost == nil, known.keeper != .keychain {
                known.sshHost = account.sshHost
                update(known)
            }
        }
        isSearching = false
    }

    /// Asks each account who it is, to show in the settings what works.
    func check() async {
        for account in accounts where account.hasToken {
            if let user = try? await ask(account, { try await $0.user() }) { users[account.id] = user }
        }
    }

    // MARK: - Match

    /// The account that a repository belongs to. The name for the host in the address says it most exactly, then the
    /// name of the account, if the repository has one.
    func account(for address: RemoteAddress, ssh: SSHConfig, named username: String? = nil) -> HostAccount? {
        let candidates = accounts.filter { $0.has(address, ssh: ssh) }
        if address.access == .ssh,
           let exact = candidates.first(where: { $0.sshHost?.lowercased() == address.server.lowercased() }) {
            return exact
        }
        if let named = candidates.first(where: { $0.username.lowercased() == username?.lowercased() }) { return named }
        let owner = address.path.split(separator: "/").first?.lowercased() ?? ""
        let owning = candidates.filter { account in
            account.username.lowercased() == owner || account.owners.contains { $0.lowercased() == owner }
        }
        return owning.first(where: \.hasToken) ?? owning.first ?? (candidates.count == 1 ? candidates[0] : nil)
    }
}
