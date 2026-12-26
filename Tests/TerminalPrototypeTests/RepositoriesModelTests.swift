import Foundation
import Testing
@testable import TerminalPrototype

@Suite(.takesTurns)
struct RepositoriesModelTests {
    /// Two repositories from the host with something to pull and something to commit, and two that are only here.
    private func model() async throws -> (Agency, RepositoriesModel) {
        let agency = try await Agency()
        for place in ["code/internal/notes", "code/lab"] {
            try await agency.sandbox.git("init", "--quiet", place, in: "")
        }
        try await agency.sandbox.clone("agency/clients/acme/shop", to: "other")
        try await agency.sandbox.otherPushes("one\n")
        try agency.sandbox.write("x\n", to: "code/internal/tools/x.txt")
        let model = RepositoriesModel(service: agency.service)
        await model.refresh()
        await model.list.fetchAll()
        return (agency, model)
    }

    @Test func repositoriesStandBelowTheirFolders() async throws {
        let (agency, model) = try await model()
        #expect(model.sections.map(\.folder) == [
            agency.sandbox.path("code/clients"), agency.sandbox.path("code/internal"), agency.sandbox.path("code"),
        ])
        #expect(model.sections.map { $0.rows.map { $0.shortPath + $0.repository.name } } == [
            ["acme/shop"], ["notes", "tools"], ["lab"],
        ])
        #expect(model.rows.map(\.path) == ["clients/acme/", "internal/", "internal/", ""])
    }

    @Test func filtersCountWhatNeedsSomething() async throws {
        let (agency, model) = try await model()
        func counts() -> [String] { model.filters.map { "\($0.filter.title) \($0.count)" } }
        #expect(counts() == ["All 4", "Changed 1", "To Pull 1", "To Push 0", "Only Here 2"])
        model.filter = .behind
        #expect(model.rows.map(\.repository.name) == ["shop"])
        model.filter = .local
        #expect(model.rows.map(\.repository.name) == ["notes", "lab"])

        // Hosts can be away.
        try FileManager.default.removeItem(
            at: agency.sandbox.folder.appending(path: "hosts/gitlab.com/agency/internal/tools.git")
        )
        await model.list.fetchAll()
        #expect(counts().last == "Problems 1")
        model.filter = .trouble
        #expect(model.rows.map(\.repository.name) == ["tools"])
        try await agency.sandbox.host("agency/internal/tools")
        await model.list.fetchAll()
        #expect(model.rows.isEmpty && counts().last == "Problems 0", "the chosen filter does not go away")

        // Someone merges in the terminal, and both sides changed the same line.
        try agency.sandbox.write("two\n", to: "code/clients/acme/shop/list.txt")
        try await agency.sandbox.commit("Mine", in: "code/clients/acme/shop")
        await #expect(throws: (any Error).self) {
            try await agency.sandbox.git("merge", "--quiet", "origin/main", in: "code/clients/acme/shop")
        }
        await model.list.readStates()
        #expect(model.rows.map(\.repository.name) == ["shop"])
    }

    @Test func aRepositoryThatWasNotReadYetIsPulledToo() async throws {
        let agency = try await Agency()
        try await agency.sandbox.clone("agency/clients/acme/shop", to: "other")
        try await agency.sandbox.otherPushes("one\n")
        let list = agency.service.list
        await list.update()
        #expect(list.waiting == 0)
        await list.pullAll()
        #expect(list.waiting == 0 && agency.sandbox.text(of: "code/clients/acme/shop/list.txt") == "one\n")
    }

    @Test func theSearchAlsoFindsFolders() async throws {
        let (_, model) = try await model()
        model.text = "acme"
        #expect(model.rows.map(\.repository.name) == ["shop"])
        model.text = "tools"
        #expect(model.rows.map(\.repository.name) == ["tools"])
        model.text = "nothing like it"
        #expect(model.rows.isEmpty)
    }

    @Test func theArrowsGoThroughTheList() async throws {
        let (_, model) = try await model()
        #expect(model.selected == nil)
        model.move(by: 1)
        #expect(model.selected?.repository.name == "shop")
        model.move(by: -1)
        #expect(model.selected?.repository.name == "shop", "the list has an end")
        for _ in 0 ..< 9 { model.move(by: 1) }
        #expect(model.selected?.repository.name == "lab")
        model.selection = nil
        model.move(by: -1)
        #expect(model.selected?.repository.name == "lab")
        model.text = "tools"
        #expect(model.selected == nil)
        model.move(by: 1)
        #expect(model.selected?.repository.name == "tools")
    }

    @Test func newFoldersAreSearchedAtOnce() async throws {
        let (agency, model) = try await model()
        try await agency.sandbox.git("init", "--quiet", "elsewhere/site", in: "")
        let settings = agency.service.settings
        settings.addProjectFolders([agency.sandbox.path("Elsewhere"), agency.sandbox.path("CODE")])
        #expect(model.list.folders == [agency.sandbox.path("code"), agency.sandbox.path("elsewhere")], "none twice")
        // One search still runs in the old folders.
        async let first: Void = model.list.update()
        settings.projectFolders = [agency.sandbox.path("elsewhere")]
        async let second: Void = model.list.update()
        _ = await (first, second)
        #expect(model.list.repositories.map(\.name) == ["site"] && !model.list.isSearching)
    }
}
