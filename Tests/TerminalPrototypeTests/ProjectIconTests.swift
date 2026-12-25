import AppKit
import Testing
@testable import TerminalPrototype

/// Looks for icons in made-up projects.
nonisolated final class ProjectIconTests {
    private let folder = FileManager.default.temporaryDirectory
        .appending(path: "project-icon-\(UUID().uuidString)").standardizedFileURL

    deinit { try? FileManager.default.removeItem(at: folder) }

    private static let filled = svg(##"<rect width="64" height="64" rx="14" fill="#2255CC"/>"##)
    private static let darkLines = svg(##"<path d="M8 32H56M32 8V56" stroke="#111" stroke-width="6"/>"##)
    private static let lightLines = svg(##"<path d="M8 32H56M32 8V56" stroke="#FFF" stroke-width="6"/>"##)
    private static let wide = svg(##"<rect width="64" height="12" fill="#2255CC"/>"##)

    private static func svg(_ content: String) -> Data {
        Data(#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" width="64" height="64">\#(content)</svg>"#.utf8)
    }

    private static func png(_ side: Int) throws -> Data {
        let picture = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        memset(try #require(picture.bitmapData), 255, picture.bytesPerRow * side)
        return try #require(picture.representation(using: .png, properties: [:]))
    }

    private func write(_ data: Data = filled, to paths: String...) throws {
        for path in paths {
            let file = folder.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
    }

    private func found(in path: String = "") -> [String] {
        ProjectIcon.files(in: folder.appending(path: path)).map { file in
            // The paths may name the temporary folder by its real place.
            file.pathComponents.drop { $0 != folder.lastPathComponent }.dropFirst().joined(separator: "/")
        }
    }

    @Test func theBestNameComesFirstEvenOneFolderDeeper() throws {
        try write(to: "logo.png", "public/favicon.svg", "public/favicon.ico", "public/icon-512.png", "public/icon-192.png")
        #expect(found() == [
            "public/favicon.svg", "public/icon-512.png", "public/icon-192.png", "public/favicon.ico", "logo.png",
        ])
    }

    @Test func variantsSmallPicturesAndOtherPeoplesFoldersDoNotCount() throws {
        try write(
            to: "logo-white.svg", "icon-16.png", "icons.svg", "node_modules/a/favicon.svg", "tests/favicon.svg",
            "Some.app/Contents/Resources/AppIcon.icns", ".cache/favicon.svg"
        )
        #expect(found().isEmpty)
    }

    @Test func aWebPageNamesItsIcon() throws {
        try write(Data(#"<link rel="icon" type="image/svg+xml" href="/rose.svg?v=2" />"#.utf8), to: "a/index.html")
        try write(to: "a/public/rose.svg", "a/public/other.svg")
        #expect(found(in: "a") == ["a/public/rose.svg"])
        for (page, link) in [("b", "/vite.svg"), ("c", "https://example.com/rose.svg"), ("d", "../a/public/rose.svg"), ("e", "gone.svg")] {
            try write(Data("<link rel='icon' href='\(link)'>".utf8), to: "\(page)/index.html")
            try write(to: "\(page)/public/vite.svg")
            #expect(found(in: page).isEmpty, "\(link)")
        }
    }

    @Test func anIconCanCarryTheNameOfTheProject() throws {
        try write(
            to: "acme-shop/brand/acme-icon-blue.svg", "acme-shop/brand/slack-app-icon-1024.png",
            "acme-shop/brand/arrow-icon.svg", "acme-shop/brand/acme-icon-16.png", "acme-shop/brand/acme-logo.svg"
        )
        #expect(found(in: "acme-shop") == [
            "acme-shop/brand/slack-app-icon-1024.png", "acme-shop/brand/acme-icon-blue.svg", "acme-shop/brand/acme-logo.svg",
        ])
    }

    @Test func aFewRepositoriesInAFolderAreOneProjectAndManyAreNot() throws {
        try write(to: "app/favicon.svg", "app/.git/HEAD", "site/.git/HEAD")
        #expect(found() == ["app/favicon.svg"])
        try write(to: "three/.git/HEAD", "four/.git/HEAD")
        #expect(found().isEmpty)
        #expect(found(in: "app") == ["app/favicon.svg"])
    }

    @Test func aRepositoryInARepositoryIsAnotherProject() throws {
        try write(to: ".git/HEAD", "library/favicon.svg", "library/.git")
        #expect(found().isEmpty)
    }

    @Test func onlyARepositoryIsSearchedDeeply() throws {
        try write(to: "a/b/c/favicon.svg")
        #expect(found().isEmpty)
        try write(to: ".git/HEAD")
        #expect(found() == ["a/b/c/favicon.svg"])
    }

    @Test func anIconNamedForTheProjectWins() throws {
        try write(to: "favicon.svg", ".idea/icon.svg")
        #expect(found() == [".idea/icon.svg"])
    }

    @Test func aFolderInARepositoryAlsoLooksAtItsRoot() throws {
        try write(to: "repo/.git/HEAD", "repo/packages/website/readme.md")
        let places = ProjectIcon.places(for: folder.appending(path: "repo/packages/website").path, home: folder)
        #expect(places.map(\.lastPathComponent) == ["website", "repo"])
        #expect(ProjectIcon.places(for: folder.appending(path: "repo").path, home: folder).count == 1)
    }

    @Test func theHomeFolderAndThoseAboveHaveNoIcon() {
        #expect(ProjectIcon.places(for: folder.path, home: folder).isEmpty)
        #expect(ProjectIcon.places(for: "/", home: folder).isEmpty)
        #expect(ProjectIcon.places(for: "", home: folder).isEmpty)
        #expect(ProjectIcon.places(for: folder.appending(path: "Downloads").path, home: folder).isEmpty)
        #expect(ProjectIcon.places(for: folder.appending(path: "Downloads/acme").path, home: folder).count == 1)
        #expect(ProjectIcon.places(for: folder.appending(path: "notes").path, home: folder).count == 1)
    }

    @Test func drawingsGetABackingThatShowsThem() async throws {
        for (picture, backing) in [
            (Self.filled, ProjectIcon.Backing.none), (Self.darkLines, .light), (Self.lightLines, .dark),
        ] {
            try write(picture, to: "favicon.svg")
            #expect(await ProjectIcon.find(for: folder.path)?.backing == backing)
        }
    }

    @Test func whatCannotBeUsedLeavesTheNextOne() async throws {
        try write(Data("no picture".utf8), to: "favicon.svg")
        try write(Self.wide, to: "icon.svg")
        try write(try Self.png(16), to: "icon.png")
        #expect(await ProjectIcon.find(for: folder.path) == nil)
        try write(try Self.png(48), to: "logo.png")
        #expect(await ProjectIcon.find(for: folder.path)?.backing == ProjectIcon.Backing.none)
    }

    @MainActor @Test func aWorkspaceFollowsItsFolder() async throws {
        try write(to: "one/favicon.svg", "two/readme.md")
        let workspace = Workspace(name: "One", folder: folder.appending(path: "one").path)
        await workspace.iconSearch?.value
        #expect(workspace.icon != nil)
        workspace.folder = folder.appending(path: "two").path
        await workspace.iconSearch?.value
        #expect(workspace.icon == nil)
    }
}
