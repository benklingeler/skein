import Foundation
import SkeinLink
import Synchronization
import Testing
@testable import TerminalPrototype

struct LocalCommandTests {
    private let shell = URL(filePath: "/bin/sh")

    private func run(
        _ script: String, input: String = "", timeout: Duration = .seconds(20), said: (@Sendable (String) -> Void)? = nil
    ) async throws -> LocalCommand.Result {
        try await LocalCommand.run(
            shell, ["-c", script], input: input, environment: ["PATH": "/usr/bin:/bin"], timeout: timeout, said: said
        )
    }

    @Test func bothOutputsAreCollected() async throws {
        let result = try await run("cat; echo wrong >&2; exit 3", input: "right")
        #expect(result.status == 3 && result.output == "right" && result.errors == "wrong\n")
        let long = try await run("yes | head -c 3000000")
        #expect(long.output.utf8.count == 3_000_000)
    }

    @Test func progressIsToldWhileItRuns() async throws {
        let parts = Mutex<[String]>([])
        _ = try await run("echo one >&2; sleep 0.3; echo two >&2") { part in parts.withLock { $0.append(part) } }
        #expect(parts.withLock { $0 } == ["one\n", "two\n"])
    }

    @Test func aProgramThatNeedsTooLongIsStopped() async throws {
        let start = ContinuousClock.now
        await #expect(throws: LocalCommand.Failure.tooSlow) { try await run("sleep 20", timeout: .milliseconds(300)) }
        #expect(.now - start < .seconds(5))
        #expect(try await run("kill -SEGV $$").status != 0, "one that crashes was not too slow")
    }

    /// The app asked for the status of a program that still ran, which ends an app.
    @Test func cancellingWaitsForTheEnd() async throws {
        let task = Task { try await run("trap 'sleep 0.5; exit 0' TERM; while :; do sleep 0.1; done") }
        try await Task.sleep(for: .milliseconds(300))
        let start = ContinuousClock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(.now - start > .milliseconds(300) && .now - start < .seconds(5))
    }

    /// Git can leave a program behind that cleans up, and that keeps the outputs open.
    @Test func aProgramLeftBehindIsNotWaitedFor() async throws {
        let start = ContinuousClock.now
        let result = try await run("echo done; sleep 8 &")
        #expect(result.output == "done\n")
        #expect(.now - start < .seconds(6))
    }

    @Test func manyRunAtTheSameTime() async throws {
        let tasks = (0 ..< 60).map { number in Task { try await run("sleep 0.2; echo \(number)").output } }
        for (number, task) in tasks.enumerated() { #expect(try await task.value == "\(number)\n") }
    }
}
