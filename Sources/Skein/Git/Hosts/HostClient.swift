import Foundation

/// What the app asks GitHub and GitLab for, in the name of one account.
nonisolated protocol HostClient: Sendable {
    /// Who the token belongs to.
    func user() async throws -> HostUser
    /// Where the account can have repositories.
    func places() async throws -> [HostPlace]

    /// The repositories of the account, the ones with the latest changes first.
    func repositories(page: Int) async throws -> HostPage<HostRepository>
    /// Nil if there is none, or none that the account may see.
    func repository(at path: String) async throws -> HostRepository?
    func createRepository(
        _ name: String, in place: HostPlace, visibility: HostVisibility, summary: String
    ) async throws -> HostRepository
    func createGroup(
        _ name: String, path: String, in parent: HostPlace, visibility: HostVisibility
    ) async throws -> HostPlace

    /// The latest request to merge a branch.
    func request(from branch: String, in path: String) async throws -> HostRequest?
    func createRequest(_ draft: RequestDraft, in path: String) async throws -> HostRequest
    /// Nil if nothing runs for the branch.
    func checks(of branch: String, commit: String, request: HostRequest?, in path: String) async throws -> HostChecks?
}

nonisolated extension HostAccount {
    func client(token: String, transport: @escaping HostAPI.Transport = HostAPI.live) -> (any HostClient)? {
        switch kind {
        case .github: GitHubClient(host: host, token: token, transport: transport)
        case .gitlab: GitLabClient(host: host, token: token, transport: transport)
        case .bitbucket, .azure, .gitea, .other: nil
        }
    }
}
