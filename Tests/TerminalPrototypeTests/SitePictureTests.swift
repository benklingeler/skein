import AppKit
import CoreImage
import IOSurface
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import TerminalPrototype

/// Draws the pictures of the website from the real window, in light and dark:
/// SITE_PICTURES=<folder> scripts/test.sh --filter SitePictureTests
/// The projects, sessions and terminal texts are made up. A home folder of its own keeps yours out of the pictures.
@Suite(.serialized)
struct SitePictureTests {
    private nonisolated static let folder = ProcessInfo.processInfo.environment["SITE_PICTURES"]
    private static let session = "6F0B3C1E-6E0D-4B7A-9C55-3D1B5F0A7E11"

    private nonisolated static let themes = ProcessInfo.processInfo.environment["SITE_THEME"].map { [$0] } ?? ["light", "dark"]

    @Test(.enabled(if: folder != nil), arguments: themes)
    func windowIsDrawn(theme: String) async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        unsetenv("NO_COLOR")
        let sandbox = try await Self.makeSandbox()
        let home = sandbox.folder.appending(path: "home")
        setenv("HOME", home.path, 1)
        setenv("CFFIXED_USER_HOME", home.path, 1)

        let store = try await Self.makeStore(home: home, git: sandbox.service)
        let controller = MainWindowController(store: store, defaults: try #require(UserDefaults(suiteName: "site-pictures")))
        let window = try #require(controller.window)
        window.setFrameAutosaveName("")
        window.appearance = NSAppearance(named: theme == "dark" ? .darkAqua : .aqua)
        window.setContentSize(NSSize(width: 1180, height: 690))
        window.orderBack(nil)
        try Self.hideBesideRetina(window)
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .seconds(3))
        Self.stage(store.panes)
        let repository = try #require(controller.gitFocus.repository)
        await repository.refresh()
        await repository.askHost()

        try await save(window, "window-\(theme).png")
        try await save(window, "window-\(theme).avif")
        try await saveCard(TerminalCard(pane: store.panes[1]), in: window.appearance, "card-\(theme).png")
        try await drawGitPanel(of: repository, in: window.appearance, theme)
        for (index, scene) in Self.scenes.enumerated() {
            scene(store.panes)
            try await Task.sleep(for: .seconds(1))
            try await save(window, "scene-\(index + 2)-\(theme).avif", width: 232)
        }
        Self.stage(store.panes)
        for width in stride(from: 380, through: 1180, by: 50) {
            window.setContentSize(NSSize(width: width, height: 600))
            try await save(window, "width-\(width)-\(theme).avif", quality: 0.5)
        }
    }

    /// The changes of the first project, with one of the files. The narrow picture, for phones, has only the list.
    private func drawGitPanel(of repository: GitRepository, in appearance: NSAppearance?, _ theme: String) async throws {
        repository.draft = "Go back to that page after the login"
        defer { repository.draft = "" }
        let model = GitPanelModel(repository: repository)
        let actions = GitPanelActions(open: { _ in }, openFolder: { _ in }, ask: { _ in }, menu: { NSMenu() }, sync: {})
        for (name, detail) in [("git", 480), ("git-narrow", 0)] as [(String, CGFloat)] {
            model.columns.detail = detail
            model.detail = detail > 0 ? .file("src/auth/callback.ts") : nil
            await model.read()
            let width = model.columns.list + (detail > 0 ? detail + 1 : 0)
            let panel = GitPanelView(model: model, actions: actions, isAlone: false).frame(width: width, height: 330)
            try await saveCard(panel, in: appearance, "\(name)-\(theme).png")
        }
    }

    /// What Skein shows under the line for "git ch", with the words of zsh, and for a command that an agent wrote.
    @Test(.enabled(if: folder != nil), arguments: themes)
    func theHelpUnderTheLineIsDrawn(theme: String) async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let appearance = NSAppearance(named: theme == "dark" ? .darkAqua : .aqua)
        let completions = [
            ("checkout", "checkout branch or paths to working tree"), ("cherry", "find commits not merged upstream"),
            ("cherry-pick", "apply changes introduced by some existing commits"),
            ("check-attr", "display gitattributes information"), ("check-ignore", "debug gitignore / exclude files"),
        ].map { Completion(text: $0.0, label: $0.0, note: $0.1, kind: .command, end: " ", before: 2, after: 0) }
        // The narrow one is for phones.
        for (name, width) in [("completions", CompletionList.width(for: completions)), ("completions-narrow", 330)] {
            let list = CompletionList(completions: completions, selected: 0, width: width, accept: { _ in })
            try await saveCard(
                list.frame(width: list.size.width, height: list.size.height), in: appearance, "\(name)-\(theme).png"
            )
        }
        let hint = QuestionHint(state: .answered("Lists the five largest files and folders, the largest first."))
        try await saveCard(hint, in: appearance, "answer-\(theme).png")
    }

    /// What happens in the sidebar after the first picture. One session needs you in each.
    private static let scenes: [([Pane]) -> Void] = [
        { panes in
            send("PostToolUse", to: panes[5]) { $0.toolName = "Bash" }
            panes[4].noteChanged(to: "Migrating invoices, 6 of 12")
            send("PreToolUse", to: panes[8]) { $0.toolName = "AskUserQuestion" }
        },
        { panes in
            send("PostToolUse", to: panes[8]) { $0.toolName = "AskUserQuestion" }
            panes[4].noteChanged(to: "Migrating invoices, 9 of 12")
            send("Stop", to: panes[5])
            send("StopFailure", to: panes[3]) { $0.error = "rate_limit" }
        },
    ]

    private static func send(
        _ name: String, to pane: Pane, minutes: Double = 0, _ change: (inout HookEvent) -> Void = { _ in }
    ) {
        var event = HookEvent(name: name, sessionID: "s")
        change(&event)
        pane.received(event, isWatched: false, now: .now.addingTimeInterval(-60 * minutes - 5))
    }

    // MARK: - The made-up projects

    /// The file that the first session works on, with the same line numbers as in its terminal.
    private static func callback(_ end: String) -> String {
        String(repeating: "\n", count: 33) + """
        export async function callback(request: Request) {
          const query = new URL(request.url).searchParams
          const code = query.get("code")
          if (!code) {
            return redirect("/login")
          }

          await exchange(code)
        \(end)
        }

        """
    }

    /// The projects are real repositories. GitHub is made up, and knows a request for the first one.
    private static func makeSandbox() async throws -> GitSandbox {
        let github = FakeHost([
            "GET user": #"{"id": 7, "login": "ada", "name": "Ada Example"}"#,
            "GET repos/acme/storefront": #"{"full_name": "acme/storefront", "default_branch": "main"}"#,
            "GET repos/acme/storefront/pulls": """
            [{"number": 128, "title": "Go back after the login", "state": "open",
              "html_url": "https://github.com/acme/storefront/pull/128", "base": {"ref": "main"}}]
            """,
        ])
        let accounts = AccountStore(transport: github.transport)
        let sandbox = try GitSandbox(accounts: accounts)
        for project in ["storefront", "billing-api", "infra"] {
            try await sandbox.host("acme/\(project)", on: "github.com")
            let folder = "home/code/\(project)"
            try await sandbox.clone("acme/\(project)", on: "github.com", to: folder)
            guard let icon = icons[project] else { continue }
            try sandbox.write(icon, to: "\(folder)/favicon.svg")
            try await sandbox.commit("Add the icon", in: folder)
            try await sandbox.git("push", "--quiet", in: folder)
        }

        let storefront = "home/code/storefront"
        try await sandbox.git("switch", "--quiet", "--create", "fix/login-redirect", in: storefront)
        try sandbox.write("export {}\n", to: "\(storefront)/src/auth/local.ts")
        try await sandbox.commit("Tell local pages from others", in: storefront)
        try await sandbox.git("push", "--quiet", "--set-upstream", "origin", "HEAD", in: storefront)
        let commit = try await sandbox.git("rev-parse", "HEAD", in: storefront)
        github["GET repos/acme/storefront/commits/\(commit)/check-runs"] =
            #"{"check_runs": [{"status": "completed", "conclusion": "success"}]}"#
        try sandbox.write(callback("  redirect(\"/\")"), to: "\(storefront)/src/auth/callback.ts")
        try await sandbox.commit("Keep the page people came from", in: storefront)
        let change = """
          const next = query.get("next")
          const local = isLocal(next)
          redirect(local ? next : "/")
        """
        try sandbox.write(callback(change), to: "\(storefront)/src/auth/callback.ts")
        try sandbox.write("export {}\n", to: "\(storefront)/src/auth/callback.test.ts")

        try await accounts.connect(
            HostAccount(kind: .github, host: "github.com", username: "", keeper: .keychain), token: "one"
        )
        try fillHome(sandbox.folder.appending(path: "home"))
        return sandbox
    }

    /// What the terminals show and run.
    private static func fillHome(_ home: URL) throws {
        try Data(claudeText.utf8).write(to: home.appending(path: "claude.txt"))
        try Data(serverText.utf8).write(to: home.appending(path: "server.txt"))
        try Data(serverProgram.utf8).write(to: home.appending(path: "vite"))
        try Data("setInterval(() => {}, 1000)".utf8).write(to: home.appending(path: "esbuild"))
        try Data().write(to: home.appending(path: ".hushlogin"))
        try Data("""
        HISTFILE=
        PROMPT='%F{8}%1~%f %# '
        case "$SITE_SCENE" in
            claude) clear; cat "$ZDOTDIR/claude.txt"; exec sleep 120 ;;
            server) clear; cat "$ZDOTDIR/server.txt"; node "$ZDOTDIR/vite"; exec sleep 120 ;;
        esac
        """.utf8).write(to: home.appending(path: ".zshrc"))
    }

    /// A shopping bag and a receipt. The third project has no icon, so its workspace shows a letter.
    private static let icons = [
        "storefront": """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32"><rect width="32" height="32" rx="7" fill="#1E7B5B"/>
        <path d="M8 12h16l-1.200 13H9.200z" fill="#fff"/>
        <path d="M12 14v-3a4 4 0 0 1 8 0v3" fill="none" stroke="#fff" stroke-width="2.200"/></svg>
        """,
        "billing-api": """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32"><rect width="32" height="32" rx="7" fill="#4B4FC4"/>
        <path d="M9 7h14v18l-3.500-2.500L16 25l-3.500-2.500L9 25z" fill="#fff"/>
        <path d="M12.500 12h7M12.500 16.500h7" stroke="#4B4FC4" stroke-width="2.200"/></svg>
        """,
    ]

    /// Restores one session from a file, so that it shows as paused.
    private static func makeStore(home: URL, git: GitService) async throws -> WorkspaceStore {
        let file = home.appending(path: "workspaces.json")
        func directory(_ project: String) -> String { home.appending(path: "code/\(project)").path }
        func environment(_ scene: String) -> [String: String] { ["SITE_SCENE": scene, "ZDOTDIR": home.path] }

        let first = WorkspaceStore(file: file) { _, directory, _ in
            TerminalSession(directory: directory, environment: environment(""))
        }
        first.workspaces[0].name = "Storefront"
        first.workspaces[0].folder = directory("storefront")
        while first.workspaces.count > 1 { first.close(first.workspaces[1]) }
        first.open(first.workspaces[0])
        first.split(.sideBySide)
        first.addTab()
        first.addTab()
        for (name, project) in [("Billing API", "billing-api"), ("Infra", "infra")] {
            first.addWorkspace(folder: directory(project), name: name)
            for _ in 0 ..< (project == "infra" ? 2 : 3) { first.addTab() }
        }
        var prompt = HookEvent(name: "UserPromptSubmit", sessionID: session)
        prompt.source = nil
        first.panes[10].received(prompt, isWatched: false)
        first.panes[10].titleChanged(to: "Draft the release notes")
        first.focus(first.panes[0])
        first.saveForQuit()

        var scenes = ["claude", "server"]
        return WorkspaceStore(file: file, services: ShellServices(settings: git.settings, git: git)) { _, directory, _ in
            TerminalSession(directory: directory, environment: environment(scenes.isEmpty ? "" : scenes.removeFirst()))
        }
    }

    /// Eleven terminals like the eleven lines of the icon, and the one in the middle needs you.
    private static func stage(_ panes: [Pane]) {
        func send(_ name: String, to index: Int, minutes: Double = 0, _ change: (inout HookEvent) -> Void = { _ in }) {
            Self.send(name, to: panes[index], minutes: minutes, change)
        }
        func title(_ index: Int, _ text: String) { panes[index].titleChanged(to: text) }

        send("UserPromptSubmit", to: 0, minutes: 2)
        for (id, subject) in [("1", "Find the cause"), ("2", "Fix the redirect"), ("3", "Add a test")] {
            send("TaskCreated", to: 0) { ($0.taskID, $0.taskSubject) = (id, subject) }
        }
        for (id, status) in [("1", "completed"), ("2", "in_progress")] {
            send("PostToolUse", to: 0) {
                $0.toolName = "TaskUpdate"
                $0.toolInput = .init(taskID: id, status: status)
            }
        }
        title(0, "Fix the login redirect")
        title(1, "pnpm dev")
        send("Stop", to: 2, minutes: 3) { $0.lastAnswer = "The import now reads the file line by line." }
        title(2, "Import large CSV files")
        send("UserPromptSubmit", to: 3, minutes: 1)
        title(3, "New date picker")
        send("UserPromptSubmit", to: 4, minutes: 9)
        panes[4].noteChanged(to: "Migrating invoices, 3 of 12")
        title(4, "Split the invoice table")
        send("PermissionRequest", to: 5, minutes: 0) {
            $0.toolName = "Bash"
            $0.toolInput = .init(command: "git push origin remove-old-flags")
        }
        title(5, "Remove old flags")
        send("Stop", to: 6, minutes: 24)
        panes[6].markSeen()
        title(6, "Explain the retry logic")
        title(7, "go test ./...")
        send("UserPromptSubmit", to: 8, minutes: 6)
        send("Stop", to: 8, minutes: 6) {
            $0.backgroundTasks = [.init(type: "subagent", status: "running"), .init(type: "subagent", status: "running")]
        }
        title(8, "Upgrade Postgres")
        title(9, "ssh staging")
    }

    private static let serverProgram = """
    require('child_process').fork(__dirname + '/esbuild')
    require('http').createServer((_, answer) => answer.end('ok')).listen(5173, '127.0.0.1')
    """

    private static let serverText = """
    \u{1B}[90m$\u{1B}[0m pnpm dev

      \u{1B}[32m\u{1B}[1mVITE\u{1B}[0m  ready in 412 ms

      \u{1B}[32m➜\u{1B}[0m  \u{1B}[1mLocal\u{1B}[0m:   \u{1B}[36mhttp://localhost:\u{1B}[1m5173\u{1B}[0m\u{1B}[36m/\u{1B}[0m
      \u{1B}[90m➜  Network: use --host to expose\u{1B}[0m

    \u{1B}[90m14:02:11\u{1B}[0m \u{1B}[36m[vite]\u{1B}[0m \u{1B}[32mhmr\u{1B}[0m \u{1B}[90m/src/auth/callback.ts\u{1B}[0m
    \u{1B}[90m14:02:11\u{1B}[0m \u{1B}[36m[vite]\u{1B}[0m \u{1B}[32mhmr\u{1B}[0m \u{1B}[90m/src/routes/login.tsx\u{1B}[0m
    \u{1B}[90m14:03:48\u{1B}[0m \u{1B}[36m[vite]\u{1B}[0m \u{1B}[32mhmr\u{1B}[0m \u{1B}[90m/src/auth/callback.ts\u{1B}[0m
    \u{1B}[90m14:04:02\u{1B}[0m GET /login?next=/orders/1182 \u{1B}[32m200\u{1B}[0m
    \u{1B}[90m14:04:05\u{1B}[0m GET /auth/callback \u{1B}[33m302\u{1B}[0m
    \u{1B}[90m14:04:05\u{1B}[0m GET /orders/1182 \u{1B}[32m200\u{1B}[0m

    """

    private static let claudeText = """
    \u{1B}[90m>\u{1B}[0m Signing in always leads to the home page.
      Go back to the page people came from.

    ⏺ I'll look at how the callback redirects.

    ⏺ \u{1B}[1mRead\u{1B}[0m(src/auth/callback.ts)
      ⎿  Read \u{1B}[1m84\u{1B}[0m lines

    ⏺ Found it. The callback drops the \u{1B}[34mnext\u{1B}[0m
      parameter and always goes to \u{1B}[34m/\u{1B}[0m.

    ⏺ \u{1B}[1mUpdate\u{1B}[0m(src/auth/callback.ts)
      ⎿  Added \u{1B}[1m3\u{1B}[0m lines, removed \u{1B}[1m1\u{1B}[0m line
         \u{1B}[90m41\u{1B}[0m    await exchange(code)
         \u{1B}[31m42 -  redirect("/")\u{1B}[0m
         \u{1B}[32m42 +  const next = query.get("next")\u{1B}[0m
         \u{1B}[32m43 +  const local = isLocal(next)\u{1B}[0m
         \u{1B}[32m44 +  redirect(local ? next : "/")\u{1B}[0m
         \u{1B}[90m45\u{1B}[0m  }

    \u{1B}[33m✻ Fixing the redirect…\u{1B}[0m \u{1B}[90m(2m 14s)\u{1B}[0m
      ⎿  \u{1B}[90m☒ Find the cause\u{1B}[0m
         \u{1B}[1m☐ Fix the redirect\u{1B}[0m
         ☐ Add a test

    \u{1B}[90m──────────────────────────────────────────\u{1B}[0m
    > \u{1B}[7m \u{1B}[0m
    \u{1B}[90m──────────────────────────────────────────\u{1B}[0m\u{1B}[?25l
    """

    // MARK: - Pictures

    private func saveCard(_ card: some View, in appearance: NSAppearance?, _ name: String) async throws {
        let content = NSHostingView(rootView: card.background(Color.brandSelection))
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 300, height: 100),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = content
        window.orderBack(nil)
        try await Task.sleep(for: .seconds(3))
        window.setContentSize(content.fittingSize)
        try await save(window, name)
        window.close()
    }

    /// A window has the resolution of the display it is on. One point of it stays on a Retina display, whichever display
    /// is the main one, and the rest where nobody sees it.
    private static func hideBesideRetina(_ window: NSWindow) throws {
        let screens = NSScreen.screens
        let retina = try #require(screens.first { $0.backingScaleFactor == 2 }, "The pictures need a Retina display.")
        let (screen, size) = (retina.frame, window.frame.size)
        let corners = [screen.minX - size.width + 1, screen.maxX - 1].flatMap { x in
            [screen.minY - size.height + 1, screen.maxY - 1].map { NSRect(origin: NSPoint(x: x, y: $0), size: size) }
        }
        let place = try #require(corners.first { corner in
            screens.allSatisfy { $0 == retina || !$0.frame.intersects(corner) }
        })
        window.setFrameOrigin(place.origin)
    }

    /// The end of the name says the format. A width, in points, cuts the picture off on the right.
    private func save(_ window: NSWindow, _ name: String, width: CGFloat? = nil, quality: Double = 0.7) async throws {
        try Self.hideBesideRetina(window)
        try await Task.sleep(for: .milliseconds(500))
        try #require(window.backingScaleFactor == 2)
        let view = try #require(window.contentView?.superview)
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: picture)
        drawTerminals(of: view, onto: picture)
        let file = URL(filePath: try #require(Self.folder)).appending(path: name)
        var image = try #require(picture.cgImage)
        if let width {
            let pixels = width * CGFloat(image.width) / view.bounds.width
            image = try #require(image.cropping(to: CGRect(x: 0, y: 0, width: pixels, height: CGFloat(image.height))))
        }
        let type = try #require(UTType(filenameExtension: file.pathExtension)).identifier as CFString
        let destination = try #require(CGImageDestinationCreateWithURL(file as CFURL, type, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
    }

    /// Ghostty draws with the GPU, which the picture of the window leaves out.
    private func drawTerminals(of root: NSView, onto picture: NSBitmapImageRep) {
        guard let context = NSGraphicsContext(bitmapImageRep: picture) else { return }
        func visit(_ view: NSView) {
            guard !view.isHidden else { return }
            for layer in [view.layer].compactMap(\.self) + (view.layer?.sublayers ?? []) {
                guard let contents = layer.contents, CFGetTypeID(contents as CFTypeRef) == IOSurfaceGetTypeID() else {
                    continue
                }
                let image = CIImage(ioSurface: unsafeDowncast(contents as AnyObject, to: IOSurface.self))
                guard let drawn = CIContext().createCGImage(image, from: image.extent) else { continue }
                draw(drawn, in: view.convert(view.bounds, to: root), like: view.layer, onto: context.cgContext)
                return
            }
            view.subviews.forEach(visit)
        }
        visit(root)
        context.flushGraphics()
    }

    /// With the round corners and the outline of the sheet around the terminal.
    private func draw(_ terminal: CGImage, in frame: NSRect, like sheet: CALayer?, onto context: CGContext) {
        let radius = sheet?.cornerRadius ?? 0
        let border = sheet?.borderWidth ?? 0
        context.saveGState()
        context.addPath(CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.clip()
        context.draw(terminal, in: frame)
        context.restoreGState()
        guard border > 0, let color = sheet?.borderColor else { return }
        let inset = radius - border / 2
        context.addPath(CGPath(
            roundedRect: frame.insetBy(dx: border / 2, dy: border / 2),
            cornerWidth: inset, cornerHeight: inset, transform: nil
        ))
        context.setStrokeColor(color)
        context.setLineWidth(border)
        context.strokePath()
    }
}
