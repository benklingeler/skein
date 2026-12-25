import Foundation
import Testing
@testable import TerminalPrototype

struct AgentIntegrationTests {
    private func temporaryFolder() throws -> URL {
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
            == .complete(HookRequest(path: "/hook", pane: pane, token: "t", body: Data("abcd".utf8))))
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

    @Test func claudeSettingsHoldAHookForEveryEvent() throws {
        let data = try AgentIntegration.claudeSettings(port: 4242)
        let settings = try #require(JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])
        let hooks = try #require(settings["hooks"])
        #expect(Set(hooks.keys) == Set(HookEvent.Name.allCases.map(\.rawValue)))
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("http://127.0.0.1:4242/hook"))
        #expect(!text.contains("Bearer"))
    }

    /// Runs a real interactive zsh with a stand-in `claude` that prints its arguments.
    @Test(arguments: [
        ("claude --model haiku", "--settings SETTINGS --model haiku"),
        ("claude --settings mine.json", "--settings mine.json"),
    ])
    func zshPassesTheSettingsToClaude(command: String, expected: String) throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let home = folder.appending(path: "home")
        let bin = folder.appending(path: "bin")
        let startup = folder.appending(path: "zsh")
        for directory in [home, bin, startup] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let settings = folder.appending(path: "settings.json")
        try Data("{}".utf8).write(to: settings)
        try Data(AgentIntegration.zshStartup.utf8).write(to: startup.appending(path: ".zshenv"))
        try Data("USER_FILE=loaded\n".utf8).write(to: home.appending(path: ".zshrc"))
        let claude = bin.appending(path: "claude")
        try Data("#!/bin/sh\necho \"args: $*\"\n".utf8).write(to: claude)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)

        let process = Process()
        process.executableURL = URL(filePath: "/bin/zsh")
        process.arguments = ["-i"]
        process.environment = [
            "HOME": home.path,
            "PATH": "\(bin.path):/usr/bin:/bin",
            "ZDOTDIR": startup.path,
            "TERMINAL_CLAUDE_SETTINGS": settings.path,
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

        #expect(text.contains("args: " + expected.replacingOccurrences(of: "SETTINGS", with: settings.path)))
        #expect(text.contains("user file: loaded"))
    }
}
