import Foundation

/// Where a repository lies on another computer, such as "git@gitlab.com:group/project.git".
nonisolated struct RemoteAddress: Hashable, Sendable {
    enum Access: Sendable {
        case ssh, web, file
    }

    let access: Access
    /// As it stands in the address. With SSH, it can be a name from ~/.ssh/config, where capital letters count.
    let host: String
    let port: Int?
    /// Without ".git" and without slashes around it, such as "group/project".
    let path: String
    /// Without a password that an address for the web can hold.
    let text: String

    init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let match = text.wholeMatch(of: /(?i)([a-z][a-z0-9+.-]*):\/\/(?:[^@\/]*@)?([^\/:]*)(?::(\d+))?\/?(.*)/) {
            let scheme = match.1.lowercased()
            let place = match.2 + (match.3.map { ":" + $0 } ?? "")
            switch scheme {
            case "ssh", "git+ssh": (access, self.text) = (.ssh, text)
            case "http", "https": (access, self.text) = (.web, "\(scheme)://\(place)/\(match.4)")
            default: (access, self.text) = (.file, text)
            }
            host = access == .file ? "" : access == .web ? match.2.lowercased() : String(match.2)
            port = match.3.flatMap { Int($0) }
            path = Self.cleaned(match.4)
        } else if let match = text.wholeMatch(of: /(?:[^@\/:]+@)?([^\/:@]+):(.+)/) {
            (access, host, port, self.text) = (.ssh, String(match.1), nil, text)
            path = Self.cleaned(match.2)
        } else {
            (access, host, port, self.text) = (.file, "", nil, text)
            path = Self.cleaned(text[...])
        }
        guard !path.isEmpty, access == .file || !host.isEmpty else { return nil }
    }

    /// The address of a repository on a server, such as "gitlab.com" or "git.acme.example:8443".
    init(_ access: Access, at server: String, path: String) {
        let parts = server.split(separator: ":", maxSplits: 1)
        (self.access, self.path) = (access, path)
        host = parts.first.map(String.init) ?? ""
        port = parts.count > 1 ? Int(parts[1]) : nil
        text = switch (access, port) {
        case (.ssh, nil): "git@\(server):\(path).git"
        case (.ssh, _): "ssh://git@\(server)/\(path).git"
        default: "https://\(server)/\(path).git"
        }
    }

    /// The host with its port, if it is not the usual one.
    var server: String { host + (port.map { ":\($0)" } ?? "") }

    private static func cleaned(_ path: Substring) -> String {
        var path = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if path.hasSuffix(".git") { path.removeLast(4) }
        return path
    }

    /// The last part of the path.
    var name: String { (path as NSString).lastPathComponent }
    /// What stands before it: a user, an organization, or a group with the ones around it.
    var owner: String { (path as NSString).deletingLastPathComponent }
}

/// The software of a host. It says where the pages of a repository are.
nonisolated enum HostKind: String, Codable, Sendable {
    case github, gitlab, bitbucket, azure, gitea, other

    init(host: String) {
        self = switch host {
        case "github.com": .github
        case "gitlab.com": .gitlab
        case "bitbucket.org": .bitbucket
        case "dev.azure.com": .azure
        case "codeberg.org", "gitea.com": .gitea
        case _ where host.contains("gitlab"): .gitlab
        case _ where host.contains("github"): .github
        case _ where host.contains("gitea") || host.contains("forgejo"): .gitea
        default: .other
        }
    }

    /// Nil where the host only has a name.
    var name: String? {
        switch self {
        case .github: "GitHub"
        case .gitlab: "GitLab"
        case .bitbucket: "Bitbucket"
        case .azure: "Azure DevOps"
        case .gitea, .other: nil
        }
    }

    /// What the host calls the question whether a branch may be merged.
    var requestName: String { self == .gitlab ? "Merge Request" : "Pull Request" }
    /// The sign before the number of one.
    var requestSign: String { self == .gitlab ? "!" : "#" }
}

/// The pages of a repository in the browser.
nonisolated struct HostPages: Equatable, Sendable {
    let kind: HostKind
    /// Such as "gitlab.com", also where the address has another name for it.
    let host: String
    /// Such as "group/project".
    let path: String
    let start: URL

    /// Nil for a repository that only lies in a folder. An address for SSH does not say which port the pages have.
    init?(_ address: RemoteAddress, ssh: SSHConfig, kind: HostKind? = nil, port webPort: Int? = nil) {
        guard let host = Self.host(of: address, ssh: ssh) else { return nil }
        self.kind = kind ?? HostKind(host: host)
        self.host = host
        // Azure DevOps has another path for SSH than for the web.
        let parts = address.path.split(separator: "/").map(String.init)
        path = self.kind == .azure && parts.first == "v3" && parts.count == 4
            ? "\(parts[1])/\(parts[2])/_git/\(parts[3])" : address.path
        let port = (address.access == .web ? address.port : webPort).map { ":\($0)" } ?? ""
        guard let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let start = URL(string: "https://\(host)\(port)/\(encoded)") else { return nil }
        self.start = start
    }

    /// The host that an address leads to, whatever name the address has for it. Nil for a folder.
    static func host(of address: RemoteAddress, ssh: SSHConfig) -> String? {
        guard address.access != .file else { return nil }
        let named = address.access == .ssh ? ssh.hostName(of: address.host) : address.host
        return webHosts[named] ?? named
    }

    /// Hosts have other names for SSH where a firewall is in the way.
    private static let webHosts = [
        "ssh.github.com": "github.com", "altssh.gitlab.com": "gitlab.com", "altssh.bitbucket.org": "bitbucket.org",
        "ssh.dev.azure.com": "dev.azure.com", "vs-ssh.visualstudio.com": "dev.azure.com",
    ]

    /// What people call the host.
    var name: String { kind.name.map { ["github.com", "gitlab.com"].contains(host) || kind == .azure ? $0 : host } ?? host }

    func branch(_ name: String) -> URL? {
        switch kind {
        case .gitlab: page("/-/tree/", name)
        case .azure: URL(string: start.absoluteString + "?version=GB" + Self.query(name))
        case .gitea: page("/src/branch/", name)
        case .bitbucket: page("/branch/", name)
        case .github, .other: page("/tree/", name)
        }
    }

    func commit(_ hash: String) -> URL? {
        switch kind {
        case .gitlab: page("/-/commit/", hash)
        case .bitbucket: page("/commits/", hash)
        case .github, .azure, .gitea, .other: page("/commit/", hash)
        }
    }

    /// The page that asks to merge a branch, filled in as far as an address can do that.
    func newRequest(from branch: String, into target: String?) -> URL? {
        switch kind {
        case .github, .gitea, .other:
            page("/compare/", (target.map { "\($0)..." } ?? "") + branch, "?expand=1")
        case .gitlab:
            URL(string: start.absoluteString + "/-/merge_requests/new?merge_request%5Bsource_branch%5D="
                + Self.query(branch) + (target.map { "&merge_request%5Btarget_branch%5D=" + Self.query($0) } ?? ""))
        case .bitbucket: URL(string: start.absoluteString + "/pull-requests/new?source=" + Self.query(branch))
        case .azure: URL(string: start.absoluteString + "/pullrequestcreate?sourceRef=" + Self.query(branch))
        }
    }

    private func page(_ folder: String, _ name: String, _ query: String = "") -> URL? {
        name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
            .flatMap { URL(string: start.absoluteString + folder + $0 + query) }
    }

    private static func query(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? text
    }
}
