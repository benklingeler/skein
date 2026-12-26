import Foundation
import Testing
@testable import TerminalPrototype

@Suite(.takesTurns)
struct GitServiceTests {
    @Test func aRepositoryIsTheSameOnEveryWayToIt() async throws {
        let sandbox = try GitSandbox()
        try await sandbox.host("acme/shop")
        try await sandbox.clone(to: "Code/shop")
        try FileManager.default.createSymbolicLink(
            at: sandbox.folder.appending(path: "link"), withDestinationURL: sandbox.folder.appending(path: "Code/shop")
        )
        let service = sandbox.service
        let shop = try #require(await service.repository(around: sandbox.path("Code/shop")))
        #expect(shop.id == sandbox.path("Code/shop") && shop.name == "shop")
        for place in ["code/SHOP", "link", "link/.git", "Code/./shop/../shop", "Code/shop/deleted/folder"] {
            #expect(await service.repository(around: sandbox.path(place)) === shop, "\(place)")
        }
        #expect(await service.repository(around: sandbox.path("Code")) == nil)
        #expect(await service.repository(around: "") == nil)
    }

    @Test func pathsAreTheOnesOfTheDisk() throws {
        let sandbox = try GitSandbox()
        try sandbox.write("x", to: "Code/Shop/x.txt")
        #expect(sandbox.path("code/shop/new/File.txt").onDisk == sandbox.path("Code/Shop/new/File.txt"))
        #expect(sandbox.path("Code/Shop/").onDisk == sandbox.path("Code/Shop"))
        #expect("/".onDisk == "/" && "".onDisk == "" && "not there".onDisk == "not there")
        // macOS has two names for the folder of temporary files.
        #expect(FileManager.default.temporaryDirectory.path.onDisk.hasPrefix("/private/var/"))
        #expect("/private/var".abbreviatingHome == "/private/var")
        #expect((NSHomeDirectory().onDisk + "/Code").abbreviatingHome == "~/Code")
        #expect((NSHomeDirectory().onDisk + "er").abbreviatingHome == NSHomeDirectory().onDisk + "er")
    }

    @Test func aWorktreeIsARepositoryOfItsOwn() async throws {
        let sandbox = try GitSandbox()
        let shop = try await sandbox.shop()
        try await sandbox.git("worktree", "add", "--quiet", "../fix", in: "mine")
        let fix = try #require(await sandbox.service.repository(around: sandbox.path("fix")))
        await fix.refresh()
        #expect(fix !== shop && fix.status.branch == "fix" && fix.folder.common == shop.folder.common)
        #expect(fix.folder.git == sandbox.path("mine/.git/worktrees/fix"))
        #expect(fix.state.remote?.address.path == "acme/shop")
    }

    @Test func gitWritesMuchThatChangesNothing() {
        let shop = GitFolder(root: "/c/shop", git: "/c/shop/.git", common: "/c/shop/.git")
        for path in ["/x.txt", "/.github/x.yml", "/.git/HEAD", "/.git/index", "/.git/refs/heads/main"] {
            #expect(GitService.matters(shop.root + path, in: shop), "\(path)")
        }
        for path in ["/.git/objects/1a/2b", "/.git/logs/HEAD", "/.git/lfs/tmp/x"] {
            #expect(!GitService.matters(shop.root + path, in: shop), "\(path)")
        }
        let tree = GitFolder(root: "/c/fix", git: "/c/shop/.git/worktrees/fix", common: "/c/shop/.git")
        #expect(GitService.matters(tree.git + "/HEAD", in: tree) && !GitService.matters(tree.git + "/logs/HEAD", in: tree))
    }

    @Test func onlyWhatIsSeenIsWatched() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        let window = NSObject()
        sandbox.service.show(repository, in: window)
        // The first look asks the host too.
        try await sandbox.wait { repository.lastFetch != nil && repository.looks > 2 }
        try sandbox.write("x\n", to: "mine/x.txt")
        try await sandbox.wait { repository.status.changes.map(\.path) == ["x.txt"] }
        sandbox.service.show(nil, in: window)
        try await Task.sleep(for: .milliseconds(1500))
        let looks = repository.looks
        try sandbox.write("y\n", to: "mine/y.txt")
        try await Task.sleep(for: .milliseconds(1500))
        #expect(repository.looks == looks)
    }

    @Test func theFirstShellSaysWhereProgramsAre() throws {
        let service = GitService(environment: ["PATH": "/nowhere"])
        service.shellStarted(path: "/usr/bin:/bin", keys: "/tmp/agent")
        #expect(service.program != nil)
        #expect(service.tools.environment["SSH_AUTH_SOCK"] == "/tmp/agent")
        service.shellStarted(path: "/usr/bin:/bin", keys: "")
        #expect(service.tools.environment["SSH_AUTH_SOCK"] == "/tmp/agent", "a shell without one takes nothing away")
    }

    @Test func theHomeFolderIsNoProject() {
        for folder in ["/Users/ada", "/Users", "/", ""] {
            #expect(!GitFolder.canBeCreated(in: folder, home: "/Users/ada"), "\(folder)")
        }
        for folder in ["/Users/ada/Code", "/Users/adam", "/opt"] {
            #expect(GitFolder.canBeCreated(in: folder, home: "/Users/ada"), "\(folder)")
        }
    }
}
