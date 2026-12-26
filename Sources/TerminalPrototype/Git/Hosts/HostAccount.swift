import Foundation

/// An account on GitHub or GitLab, also on a server of a company.
nonisolated struct HostAccount: Codable, Identifiable, Hashable, Sendable {
    /// Who keeps the token that the web API asks for.
    enum TokenKeeper: String, Codable, Sendable {
        /// The keychain of macOS.
        case keychain
        /// The command line tools of GitHub and GitLab. Skein asks them for it and keeps no copy.
        case gh, glab
        /// Nobody. Git signs in with an SSH key, and what needs the web API is missing.
        case none
    }

    var id = UUID()
    var kind: HostKind
    /// Such as "gitlab.com", with a port where it is not the usual one.
    var host: String
    var username: String
    /// The name that others see.
    var name = ""
    var keeper: TokenKeeper
    /// The name for the host in ~/.ssh/config whose key belongs to this account, or the host itself, with a port where
    /// it is not the usual one. Without it, git signs in over HTTPS.
    var sshHost: String?
    /// Who the commits in new repositories are from. Nil leaves it to the settings of git.
    var identity: GitIdentity?
    /// The first parts of the addresses that belong to it: the account itself, its organizations or its top groups.
    var owners: [String] = []

    var hasToken: Bool { keeper != .none }

    /// Without the port, as in the address of a repository.
    var hostName: String { String(host.prefix { $0 != ":" }) }
    var port: Int? { host.split(separator: ":").dropFirst().first.flatMap { Int($0) } }

    /// What people call the host.
    var hostTitle: String { kind.name.map { ["github.com", "gitlab.com"].contains(host) ? $0 : host } ?? host }

    /// How it signs in, in a few words.
    var wayIn: String {
        let token = switch keeper {
        case .keychain: "token in the keychain"
        case .gh: "signed in with gh"
        case .glab: "signed in with glab"
        case .none: nil as String?
        }
        let key = sshHost.map { $0 == hostName ? "SSH key" : "SSH key of \($0)" }
        return [host, token, key].compactMap(\.self).joined(separator: ", ")
    }

    /// The address of a repository, in the way in which this account signs in.
    func address(of path: String) -> RemoteAddress {
        sshHost.map { RemoteAddress(.ssh, at: $0, path: path) } ?? RemoteAddress(.web, at: host, path: path)
    }

    /// Whether an address leads to the server of this account. Another port is another server, but the one for SSH says
    /// nothing about the one for the web.
    func has(_ address: RemoteAddress, ssh: SSHConfig) -> Bool {
        HostPages.host(of: address, ssh: ssh) == hostName
            && (address.access == .ssh || (address.port ?? 443) == (port ?? 443))
    }

    func isSame(as other: HostAccount) -> Bool {
        host == other.host && username.lowercased() == other.username.lowercased()
    }

    /// The page that makes a token with the rights that the app needs, filled in.
    static func tokenPage(kind: HostKind, host: String) -> URL? {
        let path = kind == .gitlab
            ? "/-/user_settings/personal_access_tokens?name=Skein&scopes=api"
            : "/settings/tokens/new?description=Skein&scopes=repo,read:org,workflow"
        return URL(string: "https://\(host)\(path)")
    }

    /// The right without which a token cannot create repositories.
    static func neededScope(of kind: HostKind) -> String { kind == .gitlab ? "api" : "repo" }
}

/// What a host says about the one who signed in.
nonisolated struct HostUser: Equatable, Sendable {
    let username: String
    let name: String
    /// The address that the host uses for commits on its own pages.
    var email: String?
    /// Nil where the host does not tell what the token may do.
    var scopes: [String]?
    /// Nil for a token that does not run out.
    var expires: Date?
}
