import Foundation

/// The REST API of GitHub, https://docs.github.com/rest.
nonisolated struct GitHubClient: HostClient {
    private let api: HostAPI
    private let host: String

    init(host: String, token: String, transport: @escaping HostAPI.Transport = HostAPI.live) {
        self.host = host
        var headers = ["Accept": "application/vnd.github+json"]
        // Servers of companies can be older and refuse a version that they do not know.
        if host == "github.com" { headers["X-GitHub-Api-Version"] = "2026-03-10" }
        let base = host == "github.com" ? "https://api.github.com/" : "https://\(host)/api/v3/"
        api = HostAPI(base: URL(string: base) ?? URL(filePath: "/"), token: token, headers: headers, transport: transport)
    }

    // MARK: - Account

    private struct User: Decodable {
        let id: Int
        let login: String
        let name: String?
        let email: String?
    }

    func user() async throws -> HostUser {
        let answer = try await api.answer("GET", "user")
        let user: User = try answer.read()
        let scopes = answer.header("X-OAuth-Scopes")?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return HostUser(
            username: user.login, name: user.name ?? user.login,
            // Who hides the address gets this one, which GitHub still knows as theirs.
            email: user.email ?? "\(user.id)+\(user.login)@users.noreply.\(host)",
            scopes: scopes?.contains { !$0.isEmpty } == true ? scopes : nil,
            expires: answer.header("GitHub-Authentication-Token-Expiration").flatMap(Self.expiry)
        )
    }

    /// Reads "2027-01-31 10:20:30 UTC", also with a number for the time zone.
    private static func expiry(_ text: String) -> Date? {
        try? Date(String(text.prefix(19)), strategy: Date.ISO8601FormatStyle(dateTimeSeparator: .space, timeZone: .gmt)
            .year().month().day().dateTimeSeparator(.space).time(includingFractionalSeconds: false))
    }

    private struct Membership: Decodable {
        let role: String?
        let organization: Organization
    }

    private struct Organization: Decodable {
        let login: String
        let name: String?
        let membersCanCreateRepositories: Bool?
        let membersCanCreatePrivateRepositories: Bool?
        let membersCanCreateInternalRepositories: Bool?
        let membersCanCreatePublicRepositories: Bool?
    }

    func places() async throws -> [HostPlace] {
        async let user: User = api.get("user")
        let organizations = try await organizations()
        let own = try await user
        let personal = HostPlace(
            path: own.login, name: own.name ?? own.login, isPersonal: true, visibilities: [.private, .public]
        )
        return [personal] + organizations.sorted { $0.path.lowercased() < $1.path.lowercased() }
    }

    private func organizations() async throws -> [HostPlace] {
        var roles: [(login: String, isOwner: Bool)]
        do {
            let all: [Membership] = try await api.get("user/memberships/orgs", ["state": "active", "per_page": "100"])
            roles = all.map { ($0.organization.login, $0.role == "admin") }
        } catch HostFailure.forbidden, HostFailure.notThere {
            // Some tokens may only see the names, and some not even those.
            do {
                let all: [Organization] = try await api.get("user/orgs", ["per_page": "100"])
                roles = all.map { ($0.login, false) }
            } catch HostFailure.forbidden, HostFailure.notThere {
                roles = []
            }
        }
        return await withTaskGroup(of: HostPlace.self) { group in
            for (login, isOwner) in roles {
                group.addTask {
                    let details: Organization? = try? await api.get("orgs/\(HostAPI.encoded(login))")
                    return Self.place(login, details, isOwner: isOwner)
                }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
    }

    /// What the organization does not tell counts as allowed, and GitHub says it when it is not.
    private static func place(_ login: String, _ details: Organization?, isOwner: Bool) -> HostPlace {
        var visibilities: [HostVisibility] = []
        if isOwner || details?.membersCanCreatePrivateRepositories != false { visibilities.append(.private) }
        if details?.membersCanCreateInternalRepositories == true { visibilities.append(.internal) }
        if isOwner || details?.membersCanCreatePublicRepositories != false { visibilities.append(.public) }
        let takesRepositories = isOwner || details?.membersCanCreateRepositories != false && !visibilities.isEmpty
        return HostPlace(
            path: login, name: details?.name ?? login, takesRepositories: takesRepositories, visibilities: visibilities
        )
    }

    // MARK: - Repositories

    private struct Repository: Decodable {
        struct Parent: Decodable { let fullName: String }

        let fullName: String
        let htmlUrl: URL?
        let `private`: Bool?
        let visibility: String?
        let size: Int?
        let archived: Bool?
        let pushedAt: Date?
        let description: String?
        let parent: Parent?

        var repository: HostRepository {
            HostRepository(
                path: fullName, page: htmlUrl,
                visibility: visibility.flatMap(HostVisibility.init) ?? (self.private == false ? .public : .private),
                isArchived: archived ?? false, changed: pushedAt, summary: description ?? "", parent: parent?.fullName
            )
        }
    }

    private struct Branch: Decodable {
        let name: String
    }

    func repositories(page: Int) async throws -> HostPage<HostRepository> {
        let answer = try await api.answer("GET", "user/repos", [
            "per_page": "100", "sort": "pushed", "page": "\(page)",
            "affiliation": "owner,collaborator,organization_member",
        ])
        let items: [Repository] = try answer.read()
        let hasMore = answer.header("Link")?.contains("rel=\"next\"") == true
        return HostPage(items: items.map(\.repository), next: hasMore ? page + 1 : nil)
    }

    private func find(_ path: String) async throws -> Repository? {
        do {
            let found: Repository = try await api.get("repos/\(path)")
            return found
        } catch HostFailure.notThere {
            return nil
        }
    }

    func repository(at path: String) async throws -> HostRepository? {
        guard let found = try await find(path) else { return nil }
        var repository = found.repository
        if found.size == 0 {
            // GitHub names a main branch before there is one, and small repositories have this size too.
            let branches: [Branch] = try await api.get("repos/\(path)/branches", ["per_page": "1"])
            repository.isEmpty = branches.isEmpty
        }
        return repository
    }

    func createRepository(
        _ name: String, in place: HostPlace, visibility: HostVisibility, summary: String
    ) async throws -> HostRepository {
        var body: [String: JSONValue] = ["name": .text(name), "private": .flag(visibility != .public)]
        if !summary.isEmpty { body["description"] = .text(summary) }
        if !place.isPersonal { body["visibility"] = .text(visibility.rawValue) }
        let path = place.isPersonal ? "user/repos" : "orgs/\(HostAPI.encoded(place.path))/repos"
        let made: Repository = try await api.post(path, body)
        return made.repository
    }

    func createGroup(
        _: String, path _: String, in _: HostPlace, visibility _: HostVisibility
    ) async throws -> HostPlace {
        throw HostFailure.forbidden("GitHub has no groups inside an organization.")
    }

    // MARK: - Pull requests

    private struct Pull: Decodable {
        struct End: Decodable {
            let ref: String
            let sha: String?
        }

        let number: Int
        let title: String
        let state: String
        let draft: Bool?
        let mergedAt: Date?
        let htmlUrl: URL
        let base: End
        let head: End?

        var request: HostRequest {
            let state: HostRequest.State = if self.state == "open" {
                draft == true ? .draft : .open
            } else {
                mergedAt == nil ? .closed : .merged
            }
            return HostRequest(
                number: number, title: title, state: state, page: htmlUrl, target: base.ref, commit: head?.sha
            )
        }
    }

    /// A copy of someone else's repository has its requests there.
    private func home(of path: String) async throws -> String {
        try await find(path)?.parent?.fullName ?? path
    }

    func request(from branch: String, in path: String) async throws -> HostRequest? {
        let owner = path.split(separator: "/").first.map(String.init) ?? ""
        let pulls: [Pull] = try await api.get("repos/\(home(of: path))/pulls", [
            "head": "\(owner):\(branch)", "state": "all", "sort": "updated", "direction": "desc", "per_page": "10",
        ])
        let requests = pulls.map(\.request)
        return requests.first(where: \.isOpen) ?? requests.first
    }

    func createRequest(_ draft: RequestDraft, in path: String) async throws -> HostRequest {
        let home = try await home(of: path)
        let owner = path.split(separator: "/").first.map(String.init) ?? ""
        let made: Pull = try await api.post("repos/\(home)/pulls", [
            "title": .text(draft.title), "body": .text(draft.text), "draft": .flag(draft.isDraft),
            "head": .text(home == path ? draft.branch : "\(owner):\(draft.branch)"), "base": .text(draft.target),
        ])
        return made.request
    }

    // MARK: - Checks

    private struct Runs: Decodable {
        struct Run: Decodable {
            let status: String
            let conclusion: String?
        }

        let checkRuns: [Run]
    }

    private struct Status: Decodable {
        let state: String
        let totalCount: Int
    }

    func checks(of _: String, commit: String, request _: HostRequest?, in path: String) async throws -> HostChecks? {
        async let runs: Runs = api.get("repos/\(path)/commits/\(commit)/check-runs", ["per_page": "100"])
        async let status: Status = api.get("repos/\(path)/commits/\(commit)/status")
        var states = try await runs.checkRuns.map(Self.state)
        // Without any, the state is "pending", as if one were on its way.
        if let status = try? await status, status.totalCount > 0 {
            states.append(["success": .passed, "pending": .running][status.state] ?? .failed)
        }
        let order: [HostChecks.State] = [.failed, .running, .waiting, .stopped, .passed]
        guard let state = order.first(where: states.contains) else { return nil }
        return HostChecks(state: state, page: URL(string: "https://\(host)/\(path)/commit/\(commit)/checks"))
    }

    private static func state(of run: Runs.Run) -> HostChecks.State {
        guard run.status == "completed" else { return run.status == "waiting" ? .waiting : .running }
        return switch run.conclusion {
        case "failure", "timed_out", "startup_failure": .failed
        case "action_required": .waiting
        case "cancelled", "stale": .stopped
        default: .passed
        }
    }
}
