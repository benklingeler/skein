import Foundation
import Testing
@testable import TerminalPrototype

struct GitHubClientTests {
    private let host = FakeHost()
    private var client: GitHubClient { GitHubClient(host: "github.com", token: "t0ken", transport: host.transport) }

    @Test func aTokenTellsWhoseItIs() async throws {
        host["GET user"] = .init(200, #"{"id": 7, "login": "octo", "name": null, "email": null}"#, [
            "X-OAuth-Scopes": "repo, read:org", "GitHub-Authentication-Token-Expiration": "2027-01-31 10:20:30 UTC",
        ])
        let user = try await client.user()
        #expect(user.username == "octo" && user.name == "octo")
        #expect(user.email == "7+octo@users.noreply.github.com")
        #expect(user.scopes == ["repo", "read:org"])
        #expect(user.expires == Date(timeIntervalSince1970: 1_801_390_830))
        #expect(host.asked.first?.token == "t0ken")
        host["GET user"] = .init(200, #"{"id": 7, "login": "octo"}"#, ["X-OAuth-Scopes": ""])
        #expect(try await client.user().scopes == nil, "a token for some repositories does not tell")
    }

    @Test func organizationsSayWhatMembersMay() async throws {
        host["GET user"] = #"{"id": 7, "login": "octo", "name": "Octo Cat"}"#
        host["GET user/memberships/orgs"] = """
        [{"role": "admin", "organization": {"login": "Zoo"}}, {"role": "member", "organization": {"login": "acme"}},
         {"role": "member", "organization": {"login": "closed"}}, {"role": "member", "organization": {"login": "quiet"}}]
        """
        host["GET orgs/Zoo"] = #"{"login": "Zoo", "name": "The Zoo", "members_can_create_repositories": false}"#
        host["GET orgs/acme"] = """
        {"login": "acme", "members_can_create_repositories": true, "members_can_create_private_repositories": true,
         "members_can_create_internal_repositories": true, "members_can_create_public_repositories": false}
        """
        host["GET orgs/closed"] = #"{"login": "closed", "members_can_create_repositories": false}"#
        let places = try await client.places()
        #expect(places.map(\.path) == ["octo", "acme", "closed", "quiet", "Zoo"])
        #expect(places[0].isPersonal && places[0].name == "Octo Cat")
        #expect(places.map(\.takesRepositories) == [true, true, false, true, true])
        #expect(places[1].visibilities == [.private, .internal])
        #expect(places.filter(\.takesGroups).isEmpty)
    }

    @Test func aTokenWithoutTheRightForMembershipsStillSeesNames() async throws {
        host["GET user"] = #"{"id": 7, "login": "octo"}"#
        host["GET user/memberships/orgs"] = .init(403, #"{"message": "Resource not accessible"}"#)
        host["GET user/orgs"] = #"[{"login": "acme"}]"#
        #expect(try await client.places().map(\.path) == ["octo", "acme"])
        // A token for some repositories does not see the names either.
        host["GET user/orgs"] = .init(403, #"{"message": "Resource not accessible"}"#)
        #expect(try await client.places().map(\.path) == ["octo"])
        host["GET user/orgs"] = .init(0)
        await #expect(throws: HostFailure.noConnection) { try await client.places() }
    }

    /// GitHub names a main branch before there is one.
    @Test func anEmptyRepositoryIsKnownByItsBranches() async throws {
        func isEmpty(size: Int, branches: String) async throws -> Bool? {
            host["GET repos/octo/cat"] = .init(200, #"{"full_name": "octo/cat", "default_branch": "main", "size": \#(size)}"#)
            host["GET repos/octo/cat/branches"] = .init(200, branches)
            return try await client.repository(at: "octo/cat")?.isEmpty
        }
        #expect(try await isEmpty(size: 0, branches: "[]") == true)
        #expect(try await isEmpty(size: 0, branches: #"[{"name": "main"}]"#) == false, "small ones have this size too")
        #expect(try await isEmpty(size: 12, branches: "[]") == false)
        host["GET repos/octo/cat"] = nil
        #expect(try await client.repository(at: "octo/cat") == nil)
    }

    @Test func longListsComeInParts() async throws {
        host["GET user/repos?page=1"] = .init(200, """
        [{"full_name": "octo/cat", "html_url": "https://github.com/octo/cat", "private": false, "default_branch": "main",
          "pushed_at": "2026-05-01T10:00:00Z", "description": "Meows"}]
        """, ["Link": #"<https://api.github.com/user/repos?page=2>; rel="next", <x>; rel="last""#])
        host["GET user/repos?page=2"] = #"[{"full_name": "octo/dog", "private": true, "archived": true}]"#
        let first = try await client.repositories(page: 1)
        #expect(first.next == 2)
        #expect(first.items[0].visibility == .public && first.items[0].summary == "Meows")
        let second = try await client.repositories(page: 2)
        #expect(second.next == nil && second.items[0].isArchived)
    }

    @Test func aRepositoryIsMadeInItsPlace() async throws {
        host["POST user/repos"] = #"{"full_name": "octo/new", "private": true}"#
        host["POST orgs/acme/repos"] = .init(422, """
        {"message": "Repository creation failed.", "errors": [{"resource": "Repository", "code": "custom",
         "field": "name", "message": "name already exists on this account"}]}
        """)
        let own = HostPlace(path: "octo", name: "Octo", isPersonal: true)
        let made = try await client.createRepository("new", in: own, visibility: .private, summary: "")
        #expect(made.path == "octo/new")
        #expect(host.body(of: "POST user/repos") == .object(["name": "new", "private": true]))
        await #expect(throws: HostFailure.taken) {
            try await client.createRepository(
                "new", in: HostPlace(path: "acme", name: "Acme"), visibility: .internal, summary: "Shop"
            )
        }
        #expect(host.body(of: "POST orgs/acme/repos")
            == .object(["name": "new", "private": true, "visibility": "internal", "description": "Shop"]))
    }

    @Test func theRequestOfACopyIsInTheOriginal() async throws {
        host["GET repos/octo/cat"] = #"{"full_name": "octo/cat", "parent": {"full_name": "acme/cat"}}"#
        host["GET repos/acme/cat/pulls?head=octo%3Afix"] = """
        [{"number": 9, "title": "Old", "state": "closed", "merged_at": "2026-05-01T10:00:00Z",
          "html_url": "https://github.com/acme/cat/pull/9", "base": {"ref": "main"}},
         {"number": 8, "title": "Fix", "state": "open", "draft": true,
          "html_url": "https://github.com/acme/cat/pull/8", "base": {"ref": "main"},
          "head": {"ref": "fix", "sha": "1a2b"}}]
        """
        let request = try #require(await client.request(from: "fix", in: "octo/cat"))
        #expect(request.number == 8 && request.state == .draft, "an open one counts more than a later one")
        #expect(request.commit == "1a2b")
        host["POST repos/acme/cat/pulls"] = """
        {"number": 10, "title": "Fix", "state": "open", "html_url": "https://github.com/acme/cat/pull/10",
         "base": {"ref": "main"}}
        """
        let made = try await client.createRequest(
            RequestDraft(branch: "fix", target: "main", title: "Fix", text: "Why", isDraft: true), in: "octo/cat"
        )
        #expect(made.number == 10 && made.state == .open)
        #expect(host.body(of: "POST repos/acme/cat/pulls") == .object([
            "title": "Fix", "body": "Why", "draft": true, "head": "octo:fix", "base": "main",
        ]))
    }

    @Test func checksAreTheWorstOfAll() async throws {
        func state(_ runs: [String], status: String = #"{"state": "pending", "total_count": 0}"#) async throws -> HostChecks.State? {
            host["GET repos/octo/cat/commits/1a2b/check-runs"] = .init(200, #"{"check_runs": ["# + runs.joined(separator: ",") + "]}")
            host["GET repos/octo/cat/commits/1a2b/status"] = .init(200, status)
            return try await client.checks(of: "fix", commit: "1a2b", request: nil, in: "octo/cat")?.state
        }
        let passed = #"{"status": "completed", "conclusion": "success"}"#
        let failed = #"{"status": "completed", "conclusion": "timed_out"}"#
        let running = #"{"status": "in_progress", "conclusion": null}"#
        #expect(try await state([]) == nil, "none is not the same as one on its way")
        #expect(try await state([passed]) == .passed)
        #expect(try await state([passed, running]) == .running)
        #expect(try await state([passed, running, failed]) == .failed)
        #expect(try await state([passed], status: #"{"state": "failure", "total_count": 1}"#) == .failed)
    }

    @Test func failuresSayWhatToDo() async throws {
        host["GET user"] = .init(401, #"{"message": "Bad credentials"}"#)
        await #expect(throws: HostFailure.signedOut) { try await client.user() }
        host["GET user"] = .init(403, #"{"message": "API rate limit exceeded"}"#, [
            "X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "1800000000",
        ])
        await #expect(throws: HostFailure.tooMany(until: Date(timeIntervalSince1970: 1_800_000_000))) { try await client.user() }
        host["GET user"] = .init(403, #"{"message": "Resource not accessible by personal access token"}"#)
        await #expect(throws: HostFailure.forbidden("Resource not accessible by personal access token")) {
            try await client.user()
        }
        host["GET user"] = .init(502, "<html>")
        await #expect(throws: HostFailure.other("It answered with the number 502")) { try await client.user() }
        host["GET user"] = .init(0)
        await #expect(throws: HostFailure.noConnection) { try await client.user() }
        host["GET user"] = "[]"
        await #expect(throws: HostFailure.other("The answer has another form than expected")) { try await client.user() }
    }

    @Test func aServerOfACompanyHasItsOwnAddress() async throws {
        let client = GitHubClient(host: "github.acme.example", token: "t", transport: host.transport)
        host["GET user"] = #"{"id": 7, "login": "octo"}"#
        #expect(try await client.user().email == "7+octo@users.noreply.github.acme.example")
    }
}

struct GitLabClientTests {
    private let host = FakeHost()
    private var client: GitLabClient { GitLabClient(host: "gitlab.com", token: "t0ken", transport: host.transport) }

    @Test func aTokenTellsWhoseItIs() async throws {
        host["GET user"] = #"{"username": "tanuki", "name": "Tanuki", "email": "t@example.com", "commit_email": "c@example.com"}"#
        host["GET personal_access_tokens/self"] = #"{"scopes": ["api"], "expires_at": "2027-01-31"}"#
        let user = try await client.user()
        #expect(user.username == "tanuki" && user.email == "c@example.com")
        #expect(user.scopes == ["api"])
        #expect(user.expires == Date(timeIntervalSince1970: 1_801_353_600))
        host["GET personal_access_tokens/self"] = .init(401)
        #expect(try await client.user().scopes == nil, "the token of an app does not tell")
    }

    @Test func groupsKeepTheirStructureAndRights() async throws {
        host["GET user"] = #"{"username": "tanuki", "name": "Tanuki", "can_create_project": false}"#
        func group(_ id: Int, _ path: String, _ more: String = "") -> String {
            #"{"id": \#(id), "name": "G\#(id)", "full_path": "\#(path)", "visibility": "private"\#(more)}"#
        }
        let forDevelopers = #", "project_creation_level": "developer", "subgroup_creation_level": "maintainer""#
        let forMaintainers = #", "project_creation_level": "maintainer", "subgroup_creation_level": "owner""#
        let page1 = [
            group(1, "acme", forMaintainers), group(2, "acme/web", forDevelopers), group(3, "acme/ops", forMaintainers),
        ]
        let page2 = [
            group(4, "acme/old", forDevelopers + #", "archived": true"#),
            group(5, "acme/gone", #", "marked_for_deletion_on": "2026-12-01""#),
            #"{"id": 6, "name": "Open", "full_path": "open", "visibility": "public", "project_creation_level": "noone"}"#,
        ]
        host["GET groups?min_access_level=30&page=1"] = .init(200, "[\(page1.joined(separator: ","))]", ["X-Next-Page": "2"])
        host["GET groups?min_access_level=30&page=2"] = .init(200, "[\(page2.joined(separator: ","))]", ["X-Next-Page": ""])
        host["GET groups?min_access_level=40"] = .init(200, "[\(page1[1]), \(page1[2])]")
        host["GET groups?min_access_level=50"] = .init(200, "[\(page1[2])]")
        let places = try await client.places()
        #expect(places.map(\.path) == ["tanuki", "acme", "acme/web", "acme/ops", "open"])
        #expect(places.map(\.takesRepositories) == [false, false, true, true, false])
        #expect(places.map(\.takesGroups) == [false, false, true, true, false])
        #expect(places[2].parent == "acme" && places[2].number == 2)
        #expect(places[0].visibilities == [.private, .public], "gitlab.com has no internal ones any more")
        #expect(places[2].visibilities == [.private])
        let own = GitLabClient(host: "git.acme.example", token: "t", transport: host.transport)
        #expect(try await own.places().last?.visibilities == [.private, .internal, .public])
    }

    @Test func aProjectIsMadeInItsGroup() async throws {
        let web = HostPlace(number: 2, path: "acme/web", name: "Web", visibilities: [.private, .internal])
        host["POST projects"] = #"{"path_with_namespace": "acme/web/shop", "visibility": "private"}"#
        let made = try await client.createRepository("shop", in: web, visibility: .private, summary: "The shop")
        #expect(made.path == "acme/web/shop")
        #expect(host.body(of: "POST projects") == .object([
            "name": "shop", "path": "shop", "visibility": "private", "namespace_id": .number(2), "description": "The shop",
        ]))
        host["POST projects"] = .init(400, #"{"message": {"name": ["has already been taken"], "path": ["has already been taken"]}}"#)
        await #expect(throws: HostFailure.taken) {
            try await client.createRepository("shop", in: web, visibility: .private, summary: "")
        }

        host["POST groups"] = #"{"id": 9, "name": "New", "full_path": "acme/web/new", "visibility": "private"}"#
        let group = try await client.createGroup("New", path: "new", in: web, visibility: .private)
        #expect(group.number == 9 && group.takesRepositories && group.visibilities == [.private])
        #expect(host.body(of: "POST groups") == .object([
            "name": "New", "path": "new", "parent_id": .number(2), "visibility": "private",
        ]))
        await #expect(throws: HostFailure.self) {
            let own = HostPlace(path: "tanuki", name: "T", isPersonal: true)
            return try await client.createGroup("New", path: "new", in: own, visibility: .private)
        }
    }

    @Test func projectsAreAskedByTheirPath() async throws {
        host["GET projects/acme%2Fweb%2Fshop"] = """
        {"path_with_namespace": "acme/web/shop", "web_url": "https://gitlab.com/acme/web/shop", "default_branch": "main",
         "visibility": "internal", "forked_from_project": {"path_with_namespace": "other/shop"}}
        """
        let shop = try #require(await client.repository(at: "acme/web/shop"))
        #expect(shop.parent == "other/shop" && shop.visibility == .internal && !shop.isEmpty)
        #expect(try await client.repository(at: "acme/nothing") == nil)
        host["GET projects/acme%2Fnew"] = #"{"path_with_namespace": "acme/new", "default_branch": "main", "empty_repo": true}"#
        #expect(try await client.repository(at: "acme/new")?.isEmpty == true)
        host["GET projects?simple=true"] = .init(200, #"[{"path_with_namespace": "acme/web/shop"}]"#, ["X-Next-Page": "2"])
        let page = try await client.repositories(page: 1)
        #expect(page.next == 2 && page.items[0].visibility == nil)
    }

    @Test func requestsAndPipelinesBelongToTheBranch() async throws {
        let merge = """
        {"iid": 12, "title": "Draft: Fix", "state": "opened", "draft": true, "target_branch": "main",
         "web_url": "https://gitlab.com/acme/shop/-/merge_requests/12", "project_id": 5, "source_project_id": 5,
         "head_pipeline": {"status": "running", "web_url": "https://gitlab.com/p/1"}}
        """
        host["GET projects/acme%2Fshop"] = #"{"id": 5, "path_with_namespace": "acme/shop", "default_branch": "main"}"#
        host["GET projects/acme%2Fshop/merge_requests?source_branch=fix%2Fa"] = .init(200, "[\(merge)]")
        host["GET projects/5/merge_requests/12"] = .init(200, merge)
        let request = try #require(await client.request(from: "fix/a", in: "acme/shop"))
        #expect(request.number == 12 && request.state == .draft && request.target == "main")
        #expect(try await client.checks(of: "fix/a", commit: "1", request: request, in: "acme/shop")?.state == .running)

        host["GET projects/acme%2Fshop/pipelines?ref=main"] = #"[{"status": "canceled"}]"#
        #expect(try await client.checks(of: "main", commit: "1", request: nil, in: "acme/shop")?.state == .stopped)
        host["GET projects/acme%2Fshop/pipelines?ref=main"] = "[]"
        #expect(try await client.checks(of: "main", commit: "1", request: nil, in: "acme/shop") == nil)
        host["GET projects/acme%2Fshop/pipelines?ref=main"] = .init(403)
        #expect(try await client.checks(of: "main", commit: "1", request: nil, in: "acme/shop") == nil)

        host["POST projects/acme%2Fshop/merge_requests"] = .init(201, merge)
        _ = try await client.createRequest(
            RequestDraft(branch: "fix/a", target: "main", title: "Fix", isDraft: true), in: "acme/shop"
        )
        #expect(host.body(of: "POST projects/acme%2Fshop/merge_requests")?["title"] == "Draft: Fix")
        #expect(host.body(of: "POST projects/acme%2Fshop/merge_requests")?["target_project_id"] == nil)
    }

    @Test func theRequestOfACopyIsInTheOriginal() async throws {
        func merge(_ number: Int, from source: Int, _ state: String = "opened") -> String {
            """
            {"iid": \(number), "title": "Fix", "state": "\(state)", "target_branch": "main", "project_id": 5,
             "source_project_id": \(source), "web_url": "https://gitlab.com/acme/shop/-/merge_requests/\(number)",
             "head_pipeline": {"status": "success"}}
            """
        }
        func copy(_ more: String = "") -> FakeHost.Answer {
            .init(200, """
            {"id": 8, "path_with_namespace": "tanuki/shop", "default_branch": "main"\(more),
             "forked_from_project": {"id": 5, "path_with_namespace": "acme/shop"}}
            """)
        }
        host["GET projects/tanuki%2Fshop"] = copy()
        host["GET projects/5/merge_requests"] = .init(200, "[\(merge(14, from: 9)), \(merge(13, from: 8, "merged"))]")
        let request = try #require(await client.request(from: "main", in: "tanuki/shop"))
        #expect(request.number == 13 && request.project == 5, "someone else has a branch with this name too")
        host["GET projects/5/merge_requests"] = .init(200, "[\(merge(15, from: 8))]")
        host["GET projects/5/merge_requests/15"] = .init(200, merge(15, from: 8))
        let open = try #require(await client.request(from: "main", in: "tanuki/shop"))
        #expect(try await client.checks(of: "main", commit: "1", request: open, in: "tanuki/shop")?.state == .passed)

        host["POST projects/tanuki%2Fshop/merge_requests"] = .init(201, merge(16, from: 8))
        _ = try await client.createRequest(RequestDraft(branch: "fix", target: "main", title: "Fix"), in: "tanuki/shop")
        #expect(host.body(of: "POST projects/tanuki%2Fshop/merge_requests")?["target_project_id"] == .number(5))
        #expect(try await client.repository(at: "tanuki/shop")?.parent == "acme/shop")

        // Someone can go on alone with a copy.
        host["GET projects/tanuki%2Fshop"] = copy(#", "mr_default_target_self": true"#)
        host["GET projects/tanuki%2Fshop/merge_requests"] = "[]"
        #expect(try await client.request(from: "main", in: "tanuki/shop") == nil)
        #expect(try await client.repository(at: "tanuki/shop")?.parent == nil)
    }
}
