import Foundation
@testable import SkeinLink
import Testing
@testable import TerminalPrototype

@MainActor
struct HookServerTests {
    /// Every message has a connection of its own, and the shells do not wait for the answer. A command that seems to
    /// end before it starts would be missing in the history.
    @Test func theMessagesOfAShellArriveInTheirOrder() async throws {
        var lines: [Int] = []
        let server = try HookServer(shell: { _, message in
            if case let .prompt(line, _, _, _) = message { lines.append(line) }
            return ""
        }, handler: { _, _ in })
        let port = try await server.start()
        defer { server.stop() }

        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/bash")
        shell.arguments = ["-c", #"""
        for (( line = 1; line <= 300; line++ )); do
            body="prompt|$line|emacs|on"
            (
                exec 9<>"/dev/tcp/127.0.0.1/$1"
                printf 'POST /shell HTTP/1.1\r\nx-terminal-pane: %s\r\nx-terminal-token: %s\r\n' "$2" "$3" >&9
                printf 'content-length: %d\r\n\r\n' "${#body}" >&9
                printf '%s' "$body" | tr '|' '\0' >&9
            )
        done
        """#, "bash", "\(port)", UUID().uuidString, server.token]
        try shell.run()
        for _ in 0 ..< 1000 where lines.count < 300 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(lines == Array(1 ... 300))
    }
}
