import Foundation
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

    @Test func aFolderShowsAsNameOrPath() {
        let settings = AppSettings()
        let (shop, home) = (makePane(settings), makePane(settings, directory: NSHomeDirectory()))
        #expect(shop.displayTitle == "/tmp/shop")
        #expect(home.displayTitle == "~")
        settings.choose(.simple)
        #expect(shop.displayTitle == "shop")
        #expect(home.displayTitle == "Home")
    }
}
