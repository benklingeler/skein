import Foundation
import Testing
@testable import TerminalPrototype

struct RepositoryPlacesTests {
    /// Folders that follow the groups of a host, with some that do not.
    private let places = RepositoryPlaces([
        ("/c/clients/acme/shop", "git@gitlab.com-work:agency/teams/web/clients/acme/shop.git"),
        ("/c/clients/acme/app", "git@gitlab.com-work:agency/teams/web/clients/acme/app.git"),
        ("/c/clients/zoo/site", "git@gitlab.com-work:agency/teams/web/clients/zoo/site.git"),
        ("/c/internal/tools", "git@gitlab.com-work:agency/teams/web/internal/tools.git"),
        ("/c/internal/wiki", "git@gitlab.com-work:agency/teams/web/internal/wiki.git"),
        ("/c/internal/fonts", "git@gitlab.com-work:agency/all-hands/fonts.git"),
        ("/c/internal/reader", "git@github.com:octo/reader.git"),
        ("/c/private/octo/cat", "https://github.com/octo/cat.git"),
        ("/c/private/octo/dog", "https://github.com/octo/dog.git"),
        ("/c/scratch/nothing", nil), ("/c/scratch/copy", "/srv/copy.git"),
    ].map { path, remote in
        LocalRepository(
            folder: GitFolder(root: path, git: path + "/.git", common: path + "/.git"),
            remote: remote.flatMap(RemoteAddress.init),
            identity: path.contains("private") ? GitIdentity(name: "Octo", email: "octo@example.com") : nil
        )
    })

    @Test func aNewRepositoryGoesWhereItsNeighborsAre() throws {
        let first = try #require(places.owners(in: "/c/clients/acme").first)
        #expect(first.host == "gitlab.com-work" && first.access == .ssh)
        #expect(first.owner == "agency/teams/web/clients/acme")
        #expect(first.count == 2 && first.isExact && first.folder == "/c/clients/acme")
        #expect(first.identity == nil)
        let mixed = places.owners(in: "/c/internal").filter(\.isExact)
        #expect(mixed.map(\.owner) == ["agency/teams/web/internal", "agency/all-hands", "octo"], "most of them decide")
    }

    @Test func aNewFolderFollowsThePattern() throws {
        let client = try #require(places.owners(in: "/c/clients/New Client").first)
        #expect(client.owner == "agency/teams/web/clients/new-client")
        #expect(!client.isExact && client.count == 3 && client.folder == "/c/clients")
        let deep = try #require(places.owners(in: "/c/internal/parcel").first)
        #expect(deep.owner == "agency/teams/web/internal/parcel")
        let other = try #require(places.owners(in: "/c/research").first)
        #expect(other.owner == "agency/teams/web/research", "one level up, the folders still are the groups")
        #expect(places.owners(in: "/elsewhere").isEmpty)
    }

    @Test func theIdentityOfTheNeighborsComesAlong() throws {
        let own = try #require(places.owners(in: "/c/private/octo").first)
        #expect(own.owner == "octo" && own.access == .web && own.host == "github.com")
        #expect(own.identity?.email == "octo@example.com")
    }

    /// The answer has to be the same each time, also where as many speak for one as for another.
    @Test func neighborsThatDisagreeHaveOneAnswer() throws {
        func identity(_ emails: [String?]) -> String? {
            let places = RepositoryPlaces(emails.enumerated().map { index, email in
                LocalRepository(
                    folder: GitFolder(root: "/c/acme/\(index)", git: "/c/acme/\(index)/.git", common: "/c/acme/\(index)/.git"),
                    remote: RemoteAddress("git@gitlab.com:acme/\(index).git"),
                    identity: email.map { GitIdentity(name: "Ada", email: $0) }
                )
            })
            return places.owners(in: "/c/acme").first?.identity?.email
        }
        #expect(identity(["a@x.example", nil]) == "a@x.example")
        #expect(identity(["a@x.example", nil, nil]) == nil)
        for _ in 1 ... 20 { #expect(identity(["a@x.example", "b@x.example"]) == "b@x.example") }
    }

    @Test func aServerWithAPortIsAnotherOne() throws {
        let places = RepositoryPlaces([
            ("/c/one/shop", "ssh://git@git.acme.example:2222/one/shop.git"), ("/c/two/shop", "git@git.acme.example:two/shop.git"),
        ].map { path, remote in
            LocalRepository(
                folder: GitFolder(root: path, git: path + "/.git", common: path + "/.git"), remote: RemoteAddress(remote),
                identity: nil
            )
        })
        #expect(places.owners(in: "/c/one").first?.host == "git.acme.example:2222")
        let address = try #require(RemoteAddress("ssh://git@git.acme.example:2222/one/new.git"))
        #expect(places.folders(for: address).first == "/c/one")
        let other = try #require(RemoteAddress("ssh://git@git.acme.example:2222/two/new.git"))
        #expect(places.folders(for: other).first == "/c/two" && places.folders(for: other).count == 1, "beside the first one")
    }

    @Test func aCloneGoesIntoTheFolderOfItsGroup() throws {
        func folder(_ text: String) throws -> String? {
            let address = try #require(RemoteAddress(text))
            return places.folders(for: address).first
        }
        #expect(try folder("git@gitlab.com-work:agency/teams/web/clients/acme/new.git") == "/c/clients/acme")
        #expect(try folder("git@gitlab.com-work:agency/teams/web/clients/lake/new.git") == "/c/clients/lake")
        #expect(try folder("git@gitlab.com-work:agency/all-hands/x.git") == "/c/internal")
        #expect(try folder("https://github.com/octo/new.git") == "/c/private/octo")
        #expect(try folder("https://github.com/stranger/new.git") == "/c/private/stranger", "beside the folder of octo")
        #expect(try folder("https://bitbucket.org/octo/new.git") == nil)
    }

    @Test func namesFitIntoAddresses() {
        #expect(RepositoryPlaces.slug("Acme Shop") == "acme-shop")
        #expect(RepositoryPlaces.slug("Müller & Söhne") == "muller-sohne")
        #expect(RepositoryPlaces.slug("-x..y_z-") == "x..y_z")
    }
}

@Suite(.takesTurns)
struct RepositoryListTests {
    @Test func repositoriesAreFoundBelowTheFolders() async throws {
        let sandbox = try GitSandbox()
        try await sandbox.host("acme/shop")
        try await sandbox.clone(to: "code/clients/acme/shop")
        try await sandbox.git("config", "user.email", "ada@shop.example", in: "code/clients/acme/shop")
        for place in ["code/notes", "code/clients/acme/shop/inner", "code/app/node_modules/thing", "code/.hidden"] {
            try sandbox.write("x\n", to: "\(place)/x.txt")
            try await sandbox.git("init", "--quiet", in: place)
        }
        try FileManager.default.createSymbolicLink(
            at: sandbox.folder.appending(path: "code/link"), withDestinationURL: sandbox.folder.appending(path: "code/notes")
        )
        sandbox.service.settings.projectFolders = [sandbox.path("code"), sandbox.path("missing")]
        let list = sandbox.service.list
        #expect(!list.isKnown)
        await list.update()
        #expect(list.isKnown && !list.isSearching)
        #expect(list.repositories.map(\.id) == [sandbox.path("code/clients/acme/shop"), sandbox.path("code/notes")])
        #expect(list.repositories[0].remote?.path == "acme/shop")
        #expect(list.repositories[0].identity?.email == "ada@shop.example")
        #expect(list.repositories[1].remote == nil)
        #expect(list.places.owners(in: sandbox.path("code/clients/acme")).first?.owner == "acme")
    }

    @Test func theUsualFoldersCountWithoutASetting() async throws {
        let sandbox = try GitSandbox()
        let home = sandbox.folder.appending(path: "someone")
        for name in ["Code", "Projects", "Documents", "Music"] { try sandbox.write("x", to: "someone/\(name)/x.txt") }
        #expect(LocalRepository.usualFolders(in: home).map(\.folderName) == ["Code", "Projects"])

        // The projects can be on another disk, with a link or two to them.
        try sandbox.write("x", to: "disk/work/x.txt")
        for name in ["dev", "src"] {
            try FileManager.default.createSymbolicLink(
                at: home.appending(path: name), withDestinationURL: sandbox.folder.appending(path: "disk/work")
            )
        }
        #expect(LocalRepository.usualFolders(in: home).map(\.folderName).sorted() == ["Code", "Projects", "work"])
    }

    @Test func allArePulledWhereNothingCanGoWrong() async throws {
        let sandbox = try GitSandbox()
        for name in ["clean", "changed", "ahead"] {
            try await sandbox.host("acme/\(name)")
            try await sandbox.clone("acme/\(name)", to: "code/\(name)")
            try await sandbox.clone("acme/\(name)", to: "other")
            try await sandbox.otherPushes("one\n")
            try FileManager.default.removeItem(at: sandbox.folder.appending(path: "other"))
        }
        try sandbox.write("x\n", to: "code/changed/x.txt")
        try sandbox.write("x\n", to: "code/ahead/x.txt")
        try await sandbox.commit("Mine", in: "code/ahead")
        try sandbox.write("x\n", to: "code/alone/x.txt")
        try await sandbox.git("init", "--quiet", in: "code/alone")
        sandbox.service.settings.projectFolders = [sandbox.path("code")]
        let list = sandbox.service.list
        await list.update()
        await list.readStates()
        await list.pullAll()
        #expect(list.waiting == 0)
        let steps = try list.repositories.map { repository in
            let folder = try #require(GitFolder(root: repository.id))
            return sandbox.service.repository(folder).state.step
        }
        #expect(list.repositories.map(\.name) == ["ahead", "alone", "changed", "clean"])
        #expect(steps == [.sync(behind: 1, ahead: 1), .create, .pull(1), .fetch])
    }
}
