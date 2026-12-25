import Foundation
import SkeinLink
import Testing
@testable import TerminalPrototype

struct AgentIntegrationTests {
    private nonisolated func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "terminal-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func requestsAreParsedOnceTheyAreComplete() {
        let pane = UUID()
        let head = "POST /hook HTTP/1.1\r\nX-Terminal-Pane: \(pane)\r\nX-Terminal-Token: t\r\nContent-Length: 4\r\n\r\n"
        #expect(HookRequest.parse(Data("POST /hook HTT".utf8)) == .incomplete)
        #expect(HookRequest.parse(Data((head + "ab").utf8)) == .incomplete)
        #expect(HookRequest.parse(Data((head + "abcd").utf8))
            == .complete(HookRequest(path: "/hook", pane: pane, token: "t", agent: .claude, body: Data("abcd".utf8))))
        for (name, agent) in [("gemini", Agent.gemini), ("later", nil)] {
            let request = "POST /hook HTTP/1.1\r\nX-Terminal-Agent: \(name)\r\nContent-Length: 0\r\n\r\n"
            #expect(HookRequest.parse(Data(request.utf8))
                == .complete(HookRequest(path: "/hook", pane: nil, token: nil, agent: agent, body: Data())))
        }
        #expect(HookRequest.parse(Data("GET / HTTP/1.1\r\n\r\n".utf8)) == .invalid)
        #expect(HookRequest.parse(Data("POST / HTTP/1.1\r\nContent-Length: -1\r\n\r\n".utf8)) == .invalid)
    }

    @Test func theServerDeliversEventsOnlyWithTheRightToken() async throws {
        let (events, continuation) = AsyncStream.makeStream(of: (UUID, HookEvent).self)
        let server = try HookServer { pane, event in continuation.yield((pane, event)) }
        let port = try await server.start()
        defer { server.stop() }

        let pane = UUID()
        func send(token: String) async throws -> Int? {
            var request = URLRequest(url: try #require(URL(string: "http://127.0.0.1:\(port)/hook")))
            request.httpMethod = "POST"
            request.setValue(pane.uuidString, forHTTPHeaderField: HookRequest.paneHeader)
            request.setValue(token, forHTTPHeaderField: HookRequest.tokenHeader)
            request.httpBody = Data(#"{"hook_event_name":"Stop","session_id":"s"}"#.utf8)
            let (_, response) = try await URLSession.shared.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode
        }

        #expect(try await send(token: "wrong") == 403)
        #expect(try await send(token: server.token) == 204)
        continuation.finish()
        var received: [(UUID, HookEvent)] = []
        for await event in events { received.append(event) }
        #expect(received.map(\.0) == [pane])
        #expect(received.map(\.1.name) == ["Stop"])
    }

    private struct Hooks: Decodable {
        struct Group: Decodable { let hooks: [Hook] }
        struct Hook: Decodable { let command: String }

        let hooks: [String: [Group]]
    }

    private func pluginHooks() throws -> [String: [Hooks.Group]] {
        let file = PaneHarness.plugin.appending(path: "hooks/hooks.json")
        return try JSONDecoder().decode(Hooks.self, from: Data(contentsOf: file)).hooks
    }

    @Test func thePluginHasAHookForEveryEvent() throws {
        let hooks = try pluginHooks()
        #expect(Set(hooks.keys) == Set(HookEvent.Name.allCases.map(\.rawValue)))
        #expect(Set(hooks.values.flatMap { $0 }.flatMap(\.hooks).map(\.command)).count == 1)
    }

    /// Runs a command line in a shell with only these variables.
    private nonisolated func run(
        _ command: String, environment: [String: String], input: String = ""
    ) async throws -> (status: Int32, errors: String) {
        try await Task.detached {
            let process = Process()
            process.executableURL = URL(filePath: "/bin/sh")
            process.arguments = ["-c", command]
            process.environment = environment
            let stdin = Pipe(), errors = Pipe()
            process.standardInput = stdin
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errors
            try process.run()
            try stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
            try stdin.fileHandleForWriting.close()
            let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            return (process.terminationStatus, text)
        }.value
    }

    @Test func thePluginAndSkReachThePane() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (events, eventSink) = AsyncStream.makeStream(of: (UUID, HookEvent).self)
        let (messages, messageSink) = AsyncStream.makeStream(of: (UUID, PaneMessage).self)
        let integration = try AgentIntegration(
            folder: folder, plugin: PaneHarness.plugin, sk: PaneHarness.command,
            message: { messageSink.yield(($0, $1)) }, handler: { eventSink.yield(($0, $1)) }
        )
        try await integration.start()
        defer { integration.stop() }
        let pane = UUID()
        let environment = integration.environment(for: pane)
        let hook = try #require(try pluginHooks()["Stop"]?.first?.hooks.first?.command)
        let sk = "'\(PaneHarness.plugin.path)/bin/sk'"

        let payload = #"{"hook_event_name":"Stop","session_id":"s","last_assistant_message":"Done"}"#
        #expect(try await run(hook, environment: environment, input: payload) == (0, ""))
        let gemini = #"{"hook_event_name":"AfterAgent","session_id":"g","prompt_response":"Ready"}"#
        #expect(try await run("\(sk) hook gemini", environment: environment, input: gemini) == (0, ""))
        #expect(try await run("\(sk) status 'Deploying,  2 of 3'", environment: environment) == (0, ""))
        #expect(try await run("\(sk) status --clear", environment: environment) == (0, ""))
        #expect(try await run("\(sk) notify It is live", environment: environment) == (0, ""))
        eventSink.finish()
        messageSink.finish()

        var received: [(UUID, HookEvent)] = []
        for await event in events { received.append(event) }
        #expect(received.map(\.0) == [pane, pane])
        #expect(received.map(\.1.lastAnswer) == ["Done", "Ready"])
        #expect(received.map(\.1.agent) == [.claude, .gemini])
        var told: [(UUID, PaneMessage)] = []
        for await message in messages { told.append(message) }
        #expect(told.allSatisfy { $0.0 == pane })
        #expect(told.map(\.1) == [.status("Deploying, 2 of 3"), .status(""), .notify("It is live")])
    }

    @Test func withoutTheAppHooksStaySilentAndSkSaysWhy() async throws {
        let hook = try #require(try pluginHooks()["Stop"]?.first?.hooks.first?.command)
        let sk = "'\(PaneHarness.command.path)'"
        #expect(try await run(hook, environment: [:], input: "{}") == (0, ""))
        #expect(try await run("\(sk) status Working", environment: [:]) == (1, "sk: this is not a Skein terminal\n"))

        let gone = [
            "TERMINAL_SK": PaneHarness.command.path, "TERMINAL_PANE": UUID().uuidString,
            "TERMINAL_HOOK_TOKEN": "t", "TERMINAL_HOOK_URL": "http://127.0.0.1:9",
        ]
        #expect(try await run(hook, environment: gone, input: "{}") == (0, ""))
        #expect(try await run("\(sk) notify Done", environment: gone) == (1, "sk: Skein does not answer\n"))
    }

    @Test func toolInputsOfAnyShapeAreRead() throws {
        func input(_ json: String) throws -> HookEvent.ToolInput? {
            let payload = #"{"hook_event_name":"PreToolUse","session_id":"s","tool_input":\#(json)}"#
            return try JSONDecoder().decode(HookEvent.self, from: Data(payload.utf8)).toolInput
        }
        #expect(try input(#"{"command":"git push","description":"Push"}"#)?.summary == "git push")
        #expect(try input(#"{"questions":[{"question":"Tea or coffee?","options":[]}]}"#)?.summary == "Tea or coffee?")
        #expect(try input(#"{"file_path":"/tmp/a.txt","content":"x"}"#)?.summary == "/tmp/a.txt")
        #expect(try input(#"{"taskId":"1","status":"in_progress"}"#)?.taskID == "1")
        #expect(try input(#"{"command":{"name":"x"},"url":3}"#)?.summary == nil)
        #expect(try input("[1]")?.summary == nil)
    }

    /// Runs a real interactive zsh with stand-ins for the agents that print their arguments.
    @Test(arguments: [
        ("claude --model haiku", "--plugin-dir PLUGIN --model haiku"),
        ("claude --settings mine.json", "--plugin-dir PLUGIN --settings mine.json"),
        ("codex resume 1", "--no-daemon resume 1"),
        ("codex --remote box", "--remote box"),
        ("CODEX_HOME=/nowhere codex", ""),
        ("whence sk", nil),
    ] as [(String, String?)])
    nonisolated func zshPreparesTheAgents(command: String, expected: String?) throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let home = folder.appending(path: "home")
        let bin = folder.appending(path: "bin")
        let startup = folder.appending(path: "zsh")
        for directory in [home.appending(path: ".codex"), bin, startup] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try Data(AgentIntegration.zshStartup.utf8).write(to: startup.appending(path: ".zshenv"))
        try Data("USER_FILE=loaded\n".utf8).write(to: home.appending(path: ".zshrc"))
        try FileManager.default.copyItem(
            at: PaneHarness.agents.appending(path: "codex/hooks.json"), to: home.appending(path: ".codex/hooks.json")
        )
        for name in ["claude", "codex"] {
            let program = bin.appending(path: name)
            let script = "#!/bin/sh\n[ \"$1\" = --help ] && echo '  --no-daemon' && exit\necho \"args: $*;\"\n"
            try Data(script.utf8).write(to: program)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        }

        let process = Process()
        process.executableURL = URL(filePath: "/bin/zsh")
        process.arguments = ["-i"]
        process.environment = [
            "HOME": home.path,
            "PATH": "\(bin.path):/usr/bin:/bin",
            "ZDOTDIR": startup.path,
            "TERMINAL_CLAUDE_PLUGIN": PaneHarness.plugin.path,
            "TERMINAL_SK": PaneHarness.command.path,
        ]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = Pipe()
        try process.run()
        input.fileHandleForWriting.write(Data("\(command)\necho \"user file: $USER_FILE\"\nexit\n".utf8))
        try input.fileHandleForWriting.close()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()

        let printed = expected.map { "args: \($0);".replacingOccurrences(of: "PLUGIN", with: PaneHarness.plugin.path) }
        #expect(text.contains(printed ?? PaneHarness.command.path))
        #expect(text.contains("user file: loaded"))
    }
}
