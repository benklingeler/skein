import Foundation
import Testing
@testable import TerminalPrototype

@Suite(.takesTurns)
struct RepositoryCloneTests {
    private func project(_ path: String, day: Int = 1) -> String {
        #"{"path_with_namespace": "\#(path)", "last_activity_at": "2026-05-0\#(day)T10:00:00Z"}"#
    }

    @Test func offersAreWhatTheAccountsSee() async throws {
        let agency = try await Agency()
        // Another account on the same host sees the same.
        agency.host["GET user"] = #"{"username": "ada", "name": "Ada"}"#
        try await agency.service.accounts.connect(
            HostAccount(kind: .gitlab, host: "gitlab.com", username: "", keeper: .keychain), token: "home"
        )
        agency.host["GET projects?page=1"] = .init(
            200, "[\(project("agency/clients/ACME/shop", day: 1)), \(project("agency/internal/wiki", day: 3))]",
            ["X-Next-Page": "2"]
        )
        agency.host["GET projects?page=2"] = .init(200, "[\(project("ada/notes", day: 2))]")
        let clone = RepositoryClone(in: agency.sandbox.path("code"), service: agency.service)
        await clone.look()
        #expect(clone.waiting == 0 && clone.failures.isEmpty)
        #expect(clone.offers.map(\.repository.path) == ["agency/internal/wiki", "ada/notes", "agency/clients/ACME/shop"])
        #expect(clone.offers.map(\.folder) == [nil, nil, agency.sandbox.path("code/clients/acme/shop")])
        clone.text = "wiki"
        #expect(clone.found.map(\.repository.name) == ["wiki"])

        agency.host["GET projects?page=1"] = .init(0)
        await clone.look()
        #expect(clone.offers.isEmpty && Array(clone.failures.values) == [.noConnection, .noConnection])
    }

    @Test func addressesArePasted() async throws {
        let agency = try await Agency()
        let clone = RepositoryClone(in: agency.sandbox.path("code"), service: agency.service)
        func address(_ text: String) -> String? {
            clone.text = text
            return clone.address?.text
        }
        #expect(address(" git clone git@gitlab.com-work:agency/x.git\n") == "git@gitlab.com-work:agency/x.git")
        #expect(address("https://gitlab.com/agency/x") == "https://gitlab.com/agency/x")
        for text in ["agency/x", "shop", "https://gitlab.com", "https://gitlab.com/agency", "mail@example.com", ""] {
            #expect(address(text) == nil, "\(text)")
        }
        // The key of the account signs in where one is set.
        var account = try #require(agency.service.accounts.accounts.first)
        account.sshHost = "gitlab.com-work"
        agency.service.accounts.update(account)
        #expect(address("https://gitlab.com/agency/x") == "git@gitlab.com-work:agency/x.git")
        #expect(address("https://github.com/octo/cat") == "https://github.com/octo/cat")
    }

    @Test func aCloneGoesToItsNeighbors() async throws {
        let agency = try await Agency()
        let clone = RepositoryClone(in: agency.sandbox.path("code"), service: agency.service)
        clone.text = "git@gitlab.com-work:agency/clients/acme/app.git"
        clone.suggestParent()
        #expect(clone.folder == agency.sandbox.path("code/clients/acme/app"))
        clone.text = "https://github.com/octo/cat.git"
        clone.suggestParent()
        #expect(clone.folder == agency.sandbox.path("code/cat"))
        clone.choose(parent: agency.sandbox.path("code/internal"))
        clone.text = "git@gitlab.com-work:agency/clients/acme/app.git"
        clone.suggestParent()
        #expect(clone.folder == agency.sandbox.path("code/internal/app"), "the user knows better")
        clone.text = "git@gitlab.com-work:agency/clients/acme/tools.git"
        #expect(clone.problem?.hasSuffix("code/internal/tools is already there") == true && !clone.canRun)
    }

    @Test func aCloneIsReadyToWorkWith() async throws {
        let agency = try await Agency()
        try await agency.sandbox.host("agency/clients/acme/app")
        agency.host["GET projects"] = .init(200, "[\(project("agency/clients/acme/app"))]")
        let clone = RepositoryClone(in: agency.sandbox.path("code"), service: agency.service)
        await clone.look()
        #expect(!clone.canRun, "nothing is chosen")
        clone.selection = clone.offers.first?.id
        clone.suggestParent()
        #expect(clone.address?.text == "git@gitlab.com-work:agency/clients/acme/app.git", "as its neighbors sign in")
        let repository = try #require(await clone.run()?.value)
        #expect(clone.failure == nil && !clone.isRunning)
        #expect(repository.id == agency.sandbox.path("code/clients/acme/app"))
        #expect(repository.state.config.identity == GitIdentity(name: "Ada at Work", email: "ada@agency.example"))
        #expect(repository.state.step == .fetch && repository.notice?.text == "app is on this Mac")
        #expect(agency.service.list.repositories.map(\.name) == ["app", "shop", "tools"])
    }

    /// An address for the web does not say which of two accounts it belongs to.
    @Test func theAccountOfACloneIsRemembered() async throws {
        let (work, home) = (FakeHost.gitlab([("agency", "Agency")]), FakeHost.gitlab([]))
        home["GET user"] = #"{"username": "ada", "name": "Ada"}"#
        let accounts = AccountStore(vault: MemoryVault(), transport: { request in
            try await (request.value(forHTTPHeaderField: "Authorization") == "Bearer home" ? home : work).transport(request)
        })
        let sandbox = try GitSandbox(accounts: accounts)
        for token in ["work", "home"] {
            try await accounts.connect(
                HostAccount(kind: .gitlab, host: "gitlab.com", username: "", keeper: .keychain), token: token
            )
        }
        #expect(accounts.accounts.map(\.username) == ["ada.example", "ada"])
        work["GET projects?page=1"] = .init(200, "[\(project("agency/shop"))]")
        home["GET projects?page=1"] = .init(200, "[\(project("partner/site"))]")
        sandbox.service.settings.projectFolders = [sandbox.path("code")]
        for (path, username) in [("partner/site", "ada"), ("agency/shop", nil)] {
            try await sandbox.host(path)
            let clone = RepositoryClone(in: sandbox.path("code"), service: sandbox.service)
            await clone.look()
            clone.selection = clone.offers.first { $0.repository.path == path }?.id
            #expect(clone.address?.text == "https://gitlab.com/\(path).git")
            let repository = try #require(await clone.run()?.value)
            #expect(repository.state.config["credential.https://gitlab.com.username"] == username, "only where it is needed")
            #expect(repository.account?.username == username ?? "ada.example")
        }
    }

    @Test func aCloneThatDoesNotWorkLeavesNothing() async throws {
        let agency = try await Agency()
        let clone = RepositoryClone(in: agency.sandbox.path("code"), service: agency.service)
        clone.text = "git@gitlab.com:agency/nothing.git"
        #expect(await clone.run()?.value == nil)
        #expect(clone.failure?.reason == .notThere)
        #expect(!FileManager.default.fileExists(atPath: agency.sandbox.path("code/nothing")))
        try await agency.sandbox.host("agency/nothing")
        #expect(clone.canRun)
        #expect(await clone.run()?.value != nil && clone.failure == nil)
    }

    @Test func partsOfARepositoryComeAlong() async throws {
        let agency = try await Agency()
        let sandbox = agency.sandbox
        try await sandbox.git("config", "--global", "protocol.file.allow", "always", in: "")
        try await sandbox.host("agency/fonts")
        try await sandbox.host("agency/site")
        try await sandbox.clone("agency/site", to: "start")
        try await sandbox.git("submodule", "add", "--quiet", "git@gitlab.com:agency/fonts.git", "fonts", in: "start")
        try await sandbox.commit("Add the fonts", in: "start")
        try await sandbox.git("push", "--quiet", in: "start")
        let clone = RepositoryClone(in: sandbox.path("code"), service: agency.service)
        clone.text = "git@gitlab.com:agency/site.git"
        let site = try #require(await clone.run()?.value)
        #expect(site.notice?.text == "site is on this Mac, with its submodules")
        #expect(sandbox.text(of: "code/site/fonts/list.txt") == "one\ntwo\nthree\n")

        try FileManager.default.removeItem(at: sandbox.folder.appending(path: "hosts/gitlab.com/agency/fonts.git"))
        clone.choose(parent: sandbox.path("code/internal"))
        let other = try #require(await clone.run()?.value)
        #expect(other.notice?.text == "site is on this Mac, but its submodules could not be fetched")
    }
}
