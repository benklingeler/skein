import Foundation

/// A place on a host that a new repository can go to.
nonisolated struct RepositoryTarget: Hashable, Sendable {
    let account: HostAccount
    /// The user, organization or group, as far as it is there already.
    let place: HostPlace
    /// The groups inside of it that have to be made first, from the outside in.
    var missing: [String] = []

    /// Such as "acme/clients/nova".
    var owner: String { ([place.path] + missing).joined(separator: "/") }

    /// GitLab makes a private repository out of the first push to an address that is still free. Without a token, this
    /// is the only way.
    var isMadeByPush: Bool { !account.hasToken }

    func address(of name: String) -> RemoteAddress { account.address(of: owner + "/" + name) }
}

nonisolated extension RepositoryTarget {
    /// Finds out how much of a path is there. Nil if the account sees none of it, or may not add to it.
    init?(_ path: String, of account: HostAccount, in places: [HostPlace]) {
        let parts = path.split(separator: "/").map(String.init)
        for count in stride(from: parts.count, to: 0, by: -1) {
            let start = parts.prefix(count).joined(separator: "/").lowercased()
            guard let place = places.first(where: { $0.path.lowercased() == start }) else { continue }
            let missing = Array(parts.dropFirst(count))
            guard missing.isEmpty ? place.takesRepositories : place.takesGroups else { return nil }
            self.init(account: account, place: place, missing: missing)
            return
        }
        return nil
    }

    /// A group that other repositories on this Mac are in. Without a token nobody can ask for more.
    init?(pushingTo guess: RepositoryPlaces.Guess, ssh: SSHConfig) {
        let address = RemoteAddress(guess.access, at: guess.host, path: guess.owner)
        guard guess.isExact, guess.access == .ssh, let host = HostPages.host(of: address, ssh: ssh),
              HostKind(host: host) == .gitlab else { return nil }
        self.init(
            account: HostAccount(kind: .gitlab, host: host, username: "", keeper: .none, sshHost: guess.host),
            place: HostPlace(path: guess.owner, name: guess.owner.folderName, visibilities: [.private])
        )
    }
}
