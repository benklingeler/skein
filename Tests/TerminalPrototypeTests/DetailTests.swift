import AppKit
import Testing
@testable import TerminalPrototype

struct DetailTests {
    private func makePane(_ settings: AppSettings, directory: String = "/tmp/shop") -> Pane {
        Pane(
            id: UUID(), directory: directory, session: TerminalSession(directory: directory, environment: [:]),
            services: ShellServices(settings: settings)
        )
    }

    private func ask(for tool: String, in pane: Pane) {
        pane.received(
            HookEvent(name: HookEvent.Name.permissionRequest.rawValue, sessionID: "s", toolName: tool), isWatched: false
        )
    }

    @Test func everyLevelShowsMoreThanTheOneBefore() {
        #expect(DetailLevel.simple.details.isStrictSubset(of: DetailLevel.builder.details))
        #expect(DetailLevel.builder.details.isStrictSubset(of: DetailLevel.engineer.details))
        #expect(!DetailLevel.engineer.details.contains(.allPorts))
    }

    @Test func aChangeHoldsUntilALevelIsChosen() {
        let settings = AppSettings()
        #expect(settings.detailLevel == .engineer)
        settings.set(.allPorts, to: true)
        settings.set(.programs, to: false)
        #expect(settings.shows(.allPorts))
        #expect(!settings.shows(.programs))
        #expect(settings.shows(.gitBranch))

        settings.set(.programs, to: true)
        #expect(settings.detailChanges == ["allPorts": true])

        settings.choose(.simple)
        #expect(settings.detailChanges.isEmpty)
        #expect(Detail.allCases.allSatisfy { !settings.shows($0) })
    }

    @Test func theLevelAndItsChangesComeBackAfterARestart() throws {
        let suite = "detail-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.choose(.builder)
        settings.set(.exactUsage, to: true)

        let restarted = AppSettings(defaults: defaults)
        #expect(restarted.detailLevel == .builder)
        #expect(restarted.shows(.exactUsage))
        #expect(!restarted.shows(.programs))
    }

    @Test func aNewUserIsAskedUntilTheyChoose() throws {
        let suite = "detail-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let first = AppSettings(defaults: defaults)
        first.appStarted(isNew: true)
        #expect(first.asksForLevel == true)

        // Quit without an answer. By now there are workspaces.
        let second = AppSettings(defaults: defaults)
        second.appStarted(isNew: false)
        #expect(second.asksForLevel == true)
        second.choose(.simple)

        let third = AppSettings(defaults: defaults)
        third.appStarted(isNew: false)
        #expect(third.asksForLevel == false)
        #expect(third.detailLevel == .simple)
    }

    @Test func whoHasWorkspacesIsNeverAsked() throws {
        let suite = "detail-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let updated = AppSettings(defaults: defaults)
        updated.appStarted(isNew: false)
        #expect(updated.asksForLevel == false)
        #expect(updated.detailLevel == .engineer)

        // Not even if the workspaces are gone later.
        let restarted = AppSettings(defaults: defaults)
        restarted.appStarted(isNew: true)
        #expect(restarted.asksForLevel == false)
    }

    @Test func theQuestionClosesWithTheChoice() async throws {
        let settings = AppSettings()
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 600, height: 400), styleMask: [.titled],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.orderBack(nil)
        defer { window.close() }
        LevelQuestion.ask(settings, in: window)
        #expect(window.attachedSheet == nil)

        settings.appStarted(isNew: true)
        LevelQuestion.ask(settings, in: window)
        let sheet = try #require(window.attachedSheet)
        #expect(!sheet.preventsApplicationTerminationWhenModal)
        try await Task.sleep(for: .milliseconds(500))
        // The lowest button is the one for Engineer, the one in the middle for Builder.
        let middle = NSPoint(x: sheet.frame.width / 2, y: 20 + 57 + 8 + 57 / 2)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            sheet.sendEvent(try #require(NSEvent.mouseEvent(
                with: type, location: middle, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: sheet.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            )))
        }
        for _ in 0 ..< 50 where window.attachedSheet != nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(window.attachedSheet == nil)
        #expect(settings.detailLevel == .builder)
    }

    @Test(arguments: [
        ("Bash", "Wants to run a command"),
        ("Write", "Wants to change a file"),
        ("Web Fetch", "Wants to look something up online"),
        ("mcp__calendar__list_events", "Needs your permission"),
    ])
    func aRequestIsPutInPlainWords(tool: String, words: String) {
        let settings = AppSettings()
        let pane = makePane(settings)
        ask(for: tool, in: pane)
        #expect(pane.statusText()?.hasPrefix("Allow ") == true)
        settings.choose(.simple)
        #expect(pane.statusText() == words)
    }

    @Test func aCommandThatStartsAnAgentBecomesItsName() {
        let settings = AppSettings()
        let pane = makePane(settings)
        pane.titleChanged(to: "claude --dangerously-skip-permissions")
        #expect(pane.displayTitle == "claude --dangerously-skip-permissions")
        settings.choose(.simple)
        #expect(pane.displayTitle == "Claude")
        // Neither another command nor what the agent is about.
        pane.titleChanged(to: "claudette")
        #expect(pane.displayTitle == "claudette")
        pane.titleChanged(to: "Fix the login page")
        #expect(pane.displayTitle == "Fix the login page")
    }

    /// Shells set the folder as title at the prompt, which says no more than the folder itself.
    @Test(arguments: ["/tmp/shop", "/t/shop"]) func theFolderAsTitleIsStillTheFolder(title: String) {
        let settings = AppSettings()
        let pane = makePane(settings)
        pane.titleChanged(to: title)
        #expect(pane.isNamedAfterFolder && pane.displayTitle == "/tmp/shop")
        settings.choose(.simple)
        #expect(pane.displayTitle == "shop")
        for other in ["/tmp/other", "/x/shop", "shop", "/tmp/shop/run.sh"] {
            pane.titleChanged(to: other)
            #expect(!pane.isNamedAfterFolder && pane.displayTitle == other)
        }
    }

    @Test func aFolderShowsAsNameOrPath() {
        let settings = AppSettings()
        let (shop, home) = (makePane(settings), makePane(settings, directory: NSHomeDirectory()))
        #expect(shop.displayTitle == "/tmp/shop")
        #expect(home.displayTitle == "~")
        settings.choose(.simple)
        #expect(shop.displayTitle == "shop")
        #expect(home.displayTitle == "Home")
    }

    @Test func aRowLeavesOutTheFolderOfItsWorkspace() {
        let settings = AppSettings()
        let pane = makePane(settings)
        #expect(pane.title(below: "/tmp/shop") == "shop")
        #expect(pane.title(below: "/tmp") == "shop")
        #expect(pane.title(below: "/tmp/sho") == "/tmp/shop")
        #expect(pane.title(below: NSHomeDirectory()) == "/tmp/shop")
        #expect(makePane(settings, directory: "/tmp/shop/src/api").title(below: "/tmp/shop") == "src/api")
        #expect(makePane(settings, directory: NSHomeDirectory()).title(below: NSHomeDirectory()) == "~")
        pane.titleChanged(to: "Fix the login page")
        #expect(pane.title(below: "/tmp/shop") == "Fix the login page")
        pane.rename(to: "Server")
        #expect(pane.title(below: "/tmp/shop") == "Server")
    }
}
