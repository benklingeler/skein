import Foundation
import Testing
@testable import SkeinLink

/// Installs into a home folder of its own, with stand-ins for the agents that write down how they are called.
/// Not on the main thread, where the wait for them would hold up the tests that measure time.
nonisolated struct InstallerTests {
    private let folder: URL
    private var home: URL { folder.appending(path: "home") }
    private var support: URL { folder.appending(path: "App Support") }
    private var app: URL { folder.appending(path: "Skein.app") }
    private var calls: URL { folder.appending(path: "calls") }
    private var installed: String { "\(support.path)/app/Contents/Resources/agents" }

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "terminal-install-\(UUID().uuidString)")
            .standardizedFileURL
        for directory in [home, folder.appending(path: "bin"), app.appending(path: "Contents/Resources")] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try FileManager.default.copyItem(
            at: PaneHarness.agents, to: app.appending(path: "Contents/Resources/agents")
        )
    }

    private func add(_ program: String, script: String = "") throws {
        let file = folder.appending(path: "bin/\(program)")
        try Data("#!/bin/sh\necho \"\(program) $*\" >> '\(calls.path)'\n\(script)\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }

    private func addAll() throws {
        for agent in Agent.allCases { try add(agent.program) }
    }

    private func installer(say: @escaping (String) -> Void = { _ in }) -> Installer {
        Installer(app: app, folder: support, environment: [
            "HOME": home.path, "PATH": "\(folder.path)/bin:/usr/bin:/bin",
        ], say: say)
    }

    private func called() -> [String] {
        let text = (try? String(contentsOf: calls, encoding: .utf8)) ?? ""
        try? FileManager.default.removeItem(at: calls)
        return text.split(separator: "\n").map(String.init)
    }

    private func write(_ text: String, to path: String) throws {
        let file = home.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    private func read(_ path: String) throws -> String {
        try String(contentsOf: home.appending(path: path), encoding: .utf8)
    }

    private func target(of path: String) -> String? {
        try? FileManager.default.destinationOfSymbolicLink(atPath: home.appending(path: path).path)
    }

    @Test func everythingLeadsThroughOneLinkToTheApp() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try addAll()
        try installer().install(for: [])
        #expect(called() == [
            "claude plugin marketplace add \(installed)/claude", "claude plugin install skein@skein",
            "gemini extensions link \(installed)/gemini --consent",
        ])
        #expect(target(of: ".local/bin/sk") == "\(support.path)/app/Contents/MacOS/sk")
        #expect(try read(".agents/skills/skein/SKILL.md").contains("name: skein\n"))
        #expect(try read(".codex/hooks.json").contains("hook codex"))
        #expect(try read(".copilot/hooks/skein.json").contains("hook copilot"))

        let moved = folder.appending(path: "Moved/Skein.app")
        try FileManager.default.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: app, to: moved)
        #expect(throws: (any Error).self) { try read(".agents/skills/skein/SKILL.md") }
        try AppLink.point(to: moved, in: support)
        #expect(try read(".agents/skills/skein/SKILL.md").contains("name: skein\n"))
    }

    @Test func anUpgradeWithHomebrewKeepsTheLink() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = folder.appending(path: "Cellar/skein/0.1"), new = folder.appending(path: "Cellar/skein/0.2")
        for version in [old, new] {
            try FileManager.default.createDirectory(at: version, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: app, to: version.appending(path: "Skein.app"))
        }
        let opt = folder.appending(path: "opt")
        // Without the link of Homebrew, the app stays where it is.
        #expect(AppLink.lasting(old) == old)
        #expect(AppLink.lasting(old.appending(path: "Skein.app")).path == old.appending(path: "Skein.app").path)

        try FileManager.default.createDirectory(at: opt, withIntermediateDirectories: true)
        try AppLink.replaceLink(at: opt.appending(path: "skein"), with: old)
        try AppLink.point(to: old.appending(path: "Skein.app"), in: support)
        try AppLink.replaceLink(at: opt.appending(path: "skein"), with: new)
        try FileManager.default.removeItem(at: old)
        #expect(FileManager.default.fileExists(atPath: "\(installed)/claude"))
        #expect(AppLink.lasting(app) == app)
    }

    @Test func onlyAgentsOnThisMacAreInstalled() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try add("gemini")
        var lines: [String] = []
        try installer { lines.append($0) }.install(for: [])
        #expect(called().count == 1)
        #expect(lines.map { String($0.prefix(6)) } == ["sk    ", "Skill ", "Gemini"])
        #expect(lines[0].hasSuffix("~/.local/bin/sk, but that folder is not in your PATH"))
        #expect(!FileManager.default.fileExists(atPath: home.appending(path: ".codex").path))
        #expect(throws: Command.Failure.self) { try installer().install(for: [.codex]) }
    }

    @Test func claudeAloneNeedsNoSharedSkill() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try addAll()
        try installer().install(for: [.claude])
        #expect(called().count == 2)
        #expect(target(of: ".local/bin/sk") != nil)
        #expect(target(of: ".agents/skills/skein") == nil)
    }

    @Test func aFailureDoesNotStopTheRest() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try addAll()
        try add("claude", script: "echo first; echo 'no network' >&2; exit 1")
        var lines: [String] = []
        #expect(throws: Command.Failure(description: "1 of these could not be installed")) {
            try installer { lines.append($0) }.install(for: [])
        }
        #expect(lines.contains("Claude   failed: claude plugin marketplace add: no network"))
        #expect(called().contains { $0.hasPrefix("gemini") })
    }

    @Test func geminiIsLinkedAgainOnlyFromAnotherPlace() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try add("gemini")
        let record = ".gemini/extensions/skein/.gemini-extension-install.json"
        try write(#"{"source":"\#(installed)/gemini","type":"link"}"#, to: record)
        try installer().install(for: [.gemini])
        #expect(called().isEmpty)
        try write(#"{"source":"/elsewhere","type":"link"}"#, to: record)
        try installer().install(for: [.gemini])
        #expect(called() == [
            "gemini extensions uninstall skein", "gemini extensions link \(installed)/gemini --consent",
        ])
    }

    @Test func otherHooksOfCodexStay() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try add("codex")
        let own = #"{"hooks":{"Stop":[{"hooks":[{"command":"say done","timeout":5,"type":"command"}]}]},"note":1}"#
        try write(own, to: ".codex/hooks.json")
        try installer().install(for: [.codex])
        let first = try read(".codex/hooks.json")
        #expect(first.contains("say done"))
        try installer().install(for: [.codex])
        #expect(try read(".codex/hooks.json") == first)
        #expect(first.components(separatedBy: "hook codex").count == 9)

        try installer().uninstall(for: [.codex])
        let left = try JSONSerialization.jsonObject(with: Data(read(".codex/hooks.json").utf8)) as? NSDictionary
        #expect(left == (try JSONSerialization.jsonObject(with: Data(own.utf8)) as? NSDictionary))
    }

    @Test func aDamagedHooksFileIsNotOverwritten() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try add("codex")
        for damaged in ["{ // mine\n}", #"{"hooks":[]}"#] {
            try write(damaged, to: ".codex/hooks.json")
            #expect(throws: Command.Failure.self) { try installer().install(for: [.codex]) }
            #expect(throws: Command.Failure.self) { try installer().refresh() }
            #expect(try read(".codex/hooks.json") == damaged)
        }
    }

    @Test func whatIsNotOursStays() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try write("mine", to: ".local/bin/sk")
        try write("mine", to: ".agents/skills/skein/SKILL.md")
        #expect(throws: Command.Failure(description: "2 of these could not be installed")) {
            try installer().install(for: [])
        }
        try installer().uninstall(for: [])
        #expect(try read(".local/bin/sk") == "mine")
        #expect(try read(".agents/skills/skein/SKILL.md") == "mine")
    }

    @Test func aLinkFromAnOlderVersionIsReplaced() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(
            at: home.appending(path: ".local/bin"), withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(
            atPath: home.appending(path: ".local/bin/sk").path,
            withDestinationPath: "/Projects/terminal/build/Skein.app/Contents/MacOS/sk"
        )
        try installer().install(for: [])
        #expect(target(of: ".local/bin/sk") == "\(support.path)/app/Contents/MacOS/sk")
    }

    /// The app moves its data and then refreshes, both at the start.
    @Test func dataOfTheEarlierIDMovesAndEverythingFollows() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = folder.appending(path: EarlierData.bundleIdentifier)
        try addAll()
        try Installer(app: app, folder: old, environment: ["HOME": home.path, "PATH": "\(folder.path)/bin"]).install(for: [])
        try Data("saved".utf8).write(to: old.appending(path: "workspaces.json"))
        // What "sk install" of the new version leaves behind.
        try AppLink.point(to: app, in: support)

        #expect(EarlierData.exists(beside: support))
        try EarlierData.move(to: support)
        #expect(!EarlierData.exists(beside: support))
        try AppLink.point(to: app, in: support)
        try installer().refresh()
        #expect(try String(contentsOf: support.appending(path: "workspaces.json"), encoding: .utf8) == "saved")
        #expect(target(of: ".local/bin/sk") == "\(support.path)/app/Contents/MacOS/sk")
        #expect(target(of: ".agents/skills/skein")?.hasPrefix("\(support.path)/app/") == true)
        let plugin = "app/Contents/Resources/agents/claude/plugins/skein/skills/skein/SKILL.md"
        #expect(FileManager.default.fileExists(atPath: old.appending(path: plugin).path))
        // A second start finds nothing to do.
        try EarlierData.move(to: support)
        #expect(FileManager.default.fileExists(atPath: support.appending(path: "workspaces.json").path))
    }

    @Test func earlierSettingsDoNotReplaceNewOnes() throws {
        let (old, new) = ("skein-old-\(UUID().uuidString)", "skein-new-\(UUID().uuidString)")
        let defaults = try #require(UserDefaults(suiteName: new))
        defer { [old, new].forEach { defaults.removePersistentDomain(forName: $0) } }
        defaults.setPersistentDomain(["a": 1, "b": 1], forName: old)
        defaults.set(2, forKey: "b")
        EarlierData.copySettings(to: defaults, from: old)
        #expect(defaults.integer(forKey: "a") == 1)
        #expect(defaults.integer(forKey: "b") == 2)
    }

    @Test func uninstallingLeavesNothing() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try addAll()
        try installer().install(for: [])
        try write(#"{"enabledPlugins":{"skein@skein":true}}"#, to: ".claude/settings.json")
        try write(
            #"{"source":"\#(installed)/gemini","type":"link"}"#,
            to: ".gemini/extensions/skein/.gemini-extension-install.json"
        )
        _ = called()
        try installer().uninstall(for: [])
        #expect(called() == [
            "claude plugin uninstall skein@skein", "claude plugin marketplace remove skein",
            "gemini extensions uninstall skein",
        ])
        #expect(target(of: ".local/bin/sk") == nil)
        #expect(target(of: ".agents/skills/skein") == nil)
        #expect(!(try read(".codex/hooks.json").contains("TERMINAL_SK")))
        #expect(!FileManager.default.fileExists(atPath: home.appending(path: ".copilot/hooks/skein.json").path))
    }

    /// The app does this at each start.
    @Test func aNewVersionUpdatesTheCopiedHooksOnlyWhereTheyAreInstalled() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try addAll()
        try AppLink.point(to: app, in: support)
        try installer().refresh()
        #expect(!FileManager.default.fileExists(atPath: home.appending(path: ".codex").path))
        #expect(!FileManager.default.fileExists(atPath: home.appending(path: ".copilot").path))

        try installer().install(for: [.codex, .copilot])
        let codex = #"{"hooks":{"NewEvent":[{"hooks":[{"command":"$TERMINAL_SK new","type":"command"}]}]}}"#
        try Data(codex.utf8).write(to: app.appending(path: "Contents/Resources/agents/codex/hooks.json"))
        try Data("{}".utf8).write(to: app.appending(path: "Contents/Resources/agents/copilot/hooks.json"))
        try installer().refresh()
        let updated = try read(".codex/hooks.json")
        #expect(updated.contains("NewEvent") && !updated.contains("hook codex"))
        #expect(try read(".copilot/hooks/skein.json") == "{}")
    }
}
