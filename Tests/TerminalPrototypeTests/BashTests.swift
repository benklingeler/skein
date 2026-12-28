import Foundation
import Testing
@testable import TerminalPrototype

/// With the bash of macOS, which is from 2007. A home folder of its own keeps the user's files and history out.
@Suite(.serialized)
struct BashTests {
    private static func makeHome(profile: String = "") throws -> URL {
        let home = FileManager.default.temporaryDirectory.appending(path: "terminal-bash-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Data("export FROM_PROFILE=yes\nPS1='\\W \\$ '\n\(profile)\n".utf8)
            .write(to: home.appending(path: ".bash_profile"))
        try Data("ls -la\n#1766660000\necho Ã\n".utf8).write(to: home.appending(path: ".bash_history"))
        return home
    }

    private static func harness(
        home: URL, start: StartCommand? = nil, restarting: URL? = nil, services: ShellServices = ShellServices()
    ) async throws -> PaneHarness {
        // The login program, which starts every shell, sets the home folder of the user again.
        let shell = home.appending(path: "bash")
        try Data("#!/bin/sh\nHOME='\(home.path)' exec /bin/bash \"$@\"\n".utf8).write(to: shell)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shell.path)
        return try await PaneHarness(start: start, restarting: restarting, services: services, shell: shell.path)
    }

    @Test func itStartsWithTheFilesOfTheUserAndTheFunctionsOfTheApp() async throws {
        let home = try Self.makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let harness = try await Self.harness(home: home)
        defer { harness.close() }

        let output = try await harness.output(
            of: #"echo "$FROM_PROFILE ${ZDOTDIR-unset} ${TERMINAL_OUTPUT-unset} $(type -t claude) $(type -t ssh)";"#
        )
        #expect(output == "yes unset unset function function")
    }

    @Test func commandsArriveInTheHistory() async throws {
        let home = try Self.makeHome(profile: "HISTCONTROL=ignorespace\nHISTIGNORE='secret*'")
        defer { try? FileManager.default.removeItem(at: home) }
        let services = ShellServices()
        let harness = try await Self.harness(home: home, services: services)
        defer { harness.close() }
        let shell = harness.pane.shell

        try await harness.wait { shell.isAtPrompt }
        #expect(!shell.takesLines && !shell.canAsk)
        harness.type("echo 'grün und Ã'; false")
        harness.press(.return)
        try await harness.wait { shell.last != nil }
        #expect(shell.last?.record.command == "echo 'grün und Ã'; false")
        #expect(shell.last?.record.exitCode == 1)
        try await harness.wait { shell.isAtPrompt }
        try await harness.wait { shell.lastOutput == "grün und Ã" }

        for hidden in [" echo hidden", "secret() { :; }; secret"] {
            let previous = shell.last?.command.start
            harness.type(hidden)
            harness.press(.return)
            try await harness.wait { shell.last?.command.start != previous && shell.isAtPrompt }
            #expect(shell.last?.record.command == "", "\(hidden)")
        }
    }

    @Test func aTabStartsWithACommandLikeATypedOne() async throws {
        let home = try Self.makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let script = home.appending(path: "It's a \"test\".command")
        try Data("#!/bin/sh\necho started with $#\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let harness = try await Self.harness(home: home, start: .run(path: script.path))
        defer { harness.close() }
        let pane = try #require(harness.store.active.focusedPane)
        #expect(pane.id != harness.pane.id || harness.store.panes.count == 1)

        try await harness.wait { pane.shell.last != nil }
        #expect(pane.shell.last?.record.command.hasSuffix("test\".command'") == true)
        try await harness.wait { pane.session.text.contains("started with 0") }
    }

    @Test func theOutputComesBackAfterARestart() async throws {
        let home = try Self.makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let services = ShellServices()
        let harness = try await Self.harness(home: home, services: services)
        harness.type("echo from before")
        harness.press(.return)
        try await harness.wait { harness.pane.shell.last != nil && harness.pane.shell.isAtPrompt }
        try await harness.wait { harness.pane.session.text.contains("\nfrom before") }
        SavedOutput(in: harness.folder).save(try #require(harness.pane.savableOutput), for: harness.pane.id)
        harness.quit()

        let again = try await Self.harness(home: home, restarting: harness.folder, services: services)
        defer { again.close() }
        try await again.wait { again.pane.session.text.contains("Restored from") && again.pane.shell.isAtPrompt }
        try await again.resizeAndRunACommand()
        #expect(again.pane.session.text.contains("from before") && again.pane.session.text.contains("Restored from"))
        // The shell deletes the file right after it showed it.
        let file = SavedOutput(in: harness.folder).file(for: again.pane.id)
        try await again.wait { !FileManager.default.fileExists(atPath: file.path) }
    }

    @Test func itsHistoryFileIsRead() {
        let records = ShellHistoryFile.parseBash(Data("ls -la\n#1766660000\necho Ã\n# a note\n".utf8))
        #expect(records.map(\.command) == ["ls -la", "echo Ã", "# a note"])
        #expect(records.map(\.date) == [.distantPast, Date(timeIntervalSince1970: 1_766_660_000), .distantPast])
    }
}
