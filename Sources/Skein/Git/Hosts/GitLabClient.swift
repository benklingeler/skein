import Foundation

/// The REST API of GitLab, https://docs.gitlab.com/api/rest.
nonisolated struct GitLabClient: HostClient {
    private let api: HostAPI
    private let host: String

    init(host: String, token: String, transport: @escaping HostAPI.Transport = HostAPI.live) {
        self.host = host
        api = HostAPI(
            base: URL(string: "https://\(host)/api/v4/") ?? URL(filePath: "/"), token: token, transport: transport
        )
    }

    private func project(_ path: String) -> String { "projects/" + HostAPI.encoded(path) }

    // MARK: - Account

    private struct User: Decodable {
        let username: String
        let name: String
        let email: String?
        let commitEmail: String?
        let canCreateProject: Bool?
    }

    private struct Token: Decodable {
        let scopes: [String]?
        let expiresAt: Date?
    }

    func user() async throws -> HostUser {
        async let token: Token = api.get("personal_access_tokens/self")
        let user: User = try await api.get("user")
        // Only personal tokens tell about themselves.
        let details = try? await token
        return HostUser(
            username: user.username, name: user.name, email: user.commitEmail ?? user.email, scopes: details?.scopes,
            expires: details?.expiresAt
        )
    }

    private struct Group: Decodable {
        let id: Int
        let name: String
        let fullPath: String
        let visibility: String?
        let projectCreationLevel: String?
        let subgroupCreationLevel: String?
        let archived: Bool?
        let markedForDeletionOn: Date?
    }

    /// The numbers that GitLab has for the rights of a member.
    private enum Access: Int, CaseIterable {
        case developer = 30, maintainer = 40, owner = 50
    }

    func places() async throws -> [HostPlace] {
        async let user: User = api.get("user")
        async let all = groups(.developer)
        // The list does not say which rights the account has in a group, so it is asked once for each.
        async let maintained = groups(.maintainer)
        async let owned = groups(.owner)
        let (own, groups) = try await (user, all)
        let maintainedNumbers = try await Set(maintained.map(\.id))
        let ownedNumbers = try await Set(owned.map(\.id))

        let personal = HostPlace(
            path: own.username, name: own.name, isPersonal: true, takesRepositories: own.canCreateProject != false,
            visibilities: visibilities(upTo: "public")
        )
        return [personal] + groups.filter { $0.archived != true && $0.markedForDeletionOn == nil }.map { group in
            let access: Access = ownedNumbers.contains(group.id) ? .owner
                : maintainedNumbers.contains(group.id) ? .maintainer : .developer
            return place(group, access)
        }
    }

    private func groups(_ access: Access) async throws -> [Group] {
        var groups: [Group] = []
        var page: Int? = 1
        while let number = page, number <= 20 {
            let answer = try await api.answer("GET", "groups", [
                "min_access_level": "\(access.rawValue)", "per_page": "100", "order_by": "path", "sort": "asc",
                "page": "\(number)",
            ])
            groups += try answer.read([Group].self)
            page = answer.header("X-Next-Page").flatMap { Int($0) }
        }
        return groups
    }

    private func place(_ group: Group, _ access: Access) -> HostPlace {
        HostPlace(
            number: group.id, path: group.fullPath, name: group.name,
            takesRepositories: Self.allows(group.projectCreationLevel, access),
            takesGroups: Self.allows(group.subgroupCreationLevel, access),
            visibilities: visibilities(upTo: group.visibility ?? "private")
        )
    }

    private static func allows(_ level: String?, _ access: Access) -> Bool {
        switch level {
        case "developer": true
        case "maintainer": access.rawValue >= Access.maintainer.rawValue
        case "owner": access == .owner
        case "noone", "administrator": false
        // An older server does not say it.
        default: access.rawValue >= Access.maintainer.rawValue
        }
    }

    /// Nothing in a group can be seen by more people than the group. On gitlab.com, all of the world has an account.
    private func visibilities(upTo most: String) -> [HostVisibility] {
        let most = HostVisibility(rawValue: most) ?? .private
        return HostVisibility.allCases.filter { $0 <= most && ($0 != .internal || host != "gitlab.com") }
    }

    // MARK: - Repositories

    private struct Project: Decodable {
        struct Parent: Decodable {
            let id: Int?
            let pathWithNamespace: String
        }

        let id: Int?
        let pathWithNamespace: String
        let webUrl: URL?
        let visibility: String?
        let defaultBranch: String?
        let emptyRepo: Bool?
        let archived: Bool?
        let lastActivityAt: Date?
        let description: String?
        let forkedFromProject: Parent?
        let mrDefaultTargetSelf: Bool?

        /// The project that this one is a copy of, if its requests go there. A copy can be set to keep them.
        var original: Parent? { mrDefaultTargetSelf == true ? nil : forkedFromProject }

        var repository: HostRepository {
            HostRepository(
                path: pathWithNamespace, page: webUrl, visibility: visibility.flatMap(HostVisibility.init),
                isEmpty: emptyRepo ?? (defaultBranch == nil), isArchived: archived ?? false, changed: lastActivityAt,
                summary: description ?? "", parent: original?.pathWithNamespace
            )
        }
    }

    func repositories(page: Int) async throws -> HostPage<HostRepository> {
        let answer = try await api.answer("GET", "projects", [
            "membership": "true", "simple": "true", "archived": "false", "order_by": "last_activity_at",
            "per_page": "100", "page": "\(page)",
        ])
        let items: [Project] = try answer.read()
        return HostPage(items: items.map(\.repository), next: answer.header("X-Next-Page").flatMap { Int($0) })
    }

    func repository(at path: String) async throws -> HostRepository? {
        do {
            let found: Project = try await api.get(project(path))
            return found.repository
        } catch HostFailure.notThere {
            return nil
        }
    }

    func createRepository(
        _ name: String, in place: HostPlace, visibility: HostVisibility, summary: String
    ) async throws -> HostRepository {
        var body: [String: JSONValue] = [
            "name": .text(name), "path": .text(name), "visibility": .text(visibility.rawValue),
        ]
        if let number = place.number { body["namespace_id"] = .number(number) }
        if !summary.isEmpty { body["description"] = .text(summary) }
        let made: Project = try await api.post("projects", body)
        return made.repository
    }

    func createGroup(
        _ name: String, path: String, in parent: HostPlace, visibility: HostVisibility
    ) async throws -> HostPlace {
        guard let number = parent.number else { throw HostFailure.forbidden("New groups need another group around them.") }
        let made: Group = try await api.post("groups", [
            "name": .text(name), "path": .text(path), "parent_id": .number(number), "visibility": .text(visibility.rawValue),
        ])
        return place(made, .owner)
    }

    // MARK: - Merge requests

    private struct Merge: Decodable {
        let iid: Int
        let title: String
        let state: String
        let draft: Bool?
        let webUrl: URL
        let targetBranch: String
        let sourceProjectId: Int?
        let projectId: Int?
        let sha: String?
        let headPipeline: Pipeline?

        var request: HostRequest {
            let state: HostRequest.State = switch self.state {
            case "merged": .merged
            case "closed": .closed
            default: draft == true ? .draft : .open
            }
            return HostRequest(
                number: iid, title: title, state: state, page: webUrl, target: targetBranch, commit: sha, project: projectId
            )
        }
    }

    func request(from branch: String, in path: String) async throws -> HostRequest? {
        let own: Project = try await api.get(project(path))
        let home = own.original?.id.map { "projects/\($0)" } ?? project(path)
        let merges: [Merge] = try await api.get(home + "/merge_requests", [
            "source_branch": branch, "state": "all", "order_by": "updated_at", "per_page": "100",
        ])
        // Every copy can have a branch with this name.
        let requests = merges.filter { $0.sourceProjectId == own.id }.map(\.request)
        return requests.first(where: \.isOpen) ?? requests.first
    }

    func createRequest(_ draft: RequestDraft, in path: String) async throws -> HostRequest {
        let title = draft.isDraft && !draft.title.lowercased().hasPrefix("draft:") ? "Draft: " + draft.title : draft.title
        let own: Project = try await api.get(project(path))
        var body: [String: JSONValue] = [
            "source_branch": .text(draft.branch), "target_branch": .text(draft.target), "title": .text(title),
            "description": .text(draft.text),
        ]
        if let number = own.original?.id { body["target_project_id"] = .number(number) }
        let made: Merge = try await api.post(project(path) + "/merge_requests", body)
        return made.request
    }

    // MARK: - Pipelines

    private struct Pipeline: Decodable {
        let status: String
        let webUrl: URL?

        var checks: HostChecks {
            let state: HostChecks.State = switch status {
            case "success": .passed
            case "failed": .failed
            case "manual", "scheduled": .waiting
            case "canceled", "canceling", "skipped": .stopped
            default: .running
            }
            return HostChecks(state: state, page: webUrl)
        }
    }

    func checks(of branch: String, commit _: String, request: HostRequest?, in path: String) async throws -> HostChecks? {
        // A request can have a pipeline of its own, which does not count as one of the branch.
        if let request, request.isOpen {
            let home = request.project.map { "projects/\($0)" } ?? project(path)
            let merge: Merge = try await api.get(home + "/merge_requests/\(request.number)")
            return merge.headPipeline?.checks
        }
        do {
            let pipelines: [Pipeline] = try await api.get(project(path) + "/pipelines", ["ref": branch, "per_page": "1"])
            return pipelines.first?.checks
        } catch HostFailure.forbidden, HostFailure.notThere {
            // The project has them turned off.
            return nil
        }
    }
}
