import Accelerate
import AppKit
import SwiftUI
import Testing
@testable import TerminalPrototype

/// A list keeps its rows while it is open. After a change it has to look like one that was just opened.
@Suite(.serialized, .takesTurns)
struct ListTests {
    /// The colors of all points, four numbers for each.
    private struct Picture {
        let colors: [Float]

        /// The same view is not drawn exactly the same twice.
        func isLike(_ other: Picture) -> Bool {
            colors.count == other.colors.count && vDSP.maximumMagnitude(vDSP.subtract(colors, other.colors)) < 8
        }
    }

    /// A view in a window that is never on the screen.
    private struct Shown {
        let window: NSWindow

        init(_ view: some View, _ size: CGSize) {
            window = NSWindow(
                contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: size), styleMask: [.borderless],
                backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
            window.orderBack(nil)
        }

        func picture() throws -> Picture {
            let view = try #require(window.contentView)
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let bytes = UnsafeBufferPointer(start: bitmap.bitmapData, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
            return Picture(colors: vDSP.integerToFloatingPoint(bytes, floatingPointType: Float.self))
        }

        /// The picture when nothing moves anymore.
        func still() async throws -> Picture {
            var last = try picture()
            while true {
                try await Task.sleep(for: .milliseconds(200))
                let next = try picture()
                if next.isLike(last) { return next }
                last = next
            }
        }

        func type(_ text: String) throws {
            func field(in view: NSView?) -> NSTextField? {
                view as? KeyboardField ?? view?.subviews.lazy.compactMap(field).first
            }
            let field = try #require(field(in: window.contentView))
            field.stringValue = text
            field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
        }
    }

    /// Changes something while the view is open, or types into its field, and compares it with a new one.
    private func compare(
        _ view: some View, _ size: CGSize = CGSize(width: 400, height: 400), in sandbox: GitSandbox, typing text: String? = nil,
        at place: SourceLocation = #_sourceLocation, after change: () async -> Void = {}
    ) async throws {
        let old = Shown(view, size)
        defer { old.window.close() }
        let before = try await old.still()
        await change()
        let new = Shown(view, size)
        defer { new.window.close() }
        if let text {
            _ = try await new.still()
            for shown in [old, new] { try shown.type(text) }
        }
        try await sandbox.wait(every: .milliseconds(200), for: {
            guard let now = try? old.picture(), let wanted = try? new.picture() else { return false }
            return now.isLike(wanted) && !now.isLike(before)
        }, at: place)
    }

    private static let actions = GitPanelActions(
        open: { _ in }, openFolder: { _ in }, ask: { _ in }, menu: { NSMenu() }, sync: {}
    )

    @Test func aResolvedFileIsNoConflictAnymore() async throws {
        let sandbox = try GitSandbox()
        let repository = try await sandbox.shop()
        try await sandbox.otherPushes("one\ntheirs\nthree\n")
        try sandbox.write("one\nmine\nthree\n", to: "mine/list.txt")
        _ = await repository.commit("Mine").value
        _ = await repository.sync()?.value
        try #require(repository.status.conflicts.count == 1)
        let model = GitPanelModel(repository: repository)
        await model.read()
        try await compare(GitPanelView(model: model, actions: Self.actions), in: sandbox) {
            _ = await repository.resolve(repository.status.conflicts, with: .mine).value
        }
    }

    @Test func theFirstBranchThatFitsIsSelected() async throws {
        let sandbox = try GitSandbox()
        let model = GitPanelModel(repository: try await sandbox.shop(), page: .branches)
        await model.read()
        try await compare(GitPanelView(model: model, actions: Self.actions), in: sandbox, typing: "mai")
    }

    @Test func foundRepositoriesTellTheirWholePath() async throws {
        let agency = try await Agency()
        let model = RepositoriesModel(service: agency.service)
        await model.refresh()
        let actions = RepositoriesView.Actions(
            open: { _ in }, openTab: { _ in }, publish: { _ in }, create: {}, clone: {}, chooseFolder: {}, installGit: {},
            ask: { _ in }
        )
        try await compare(
            RepositoriesView(model: model, actions: actions), CGSize(width: 800, height: 400), in: agency.sandbox
        ) { model.text = "shop" }
    }
}
