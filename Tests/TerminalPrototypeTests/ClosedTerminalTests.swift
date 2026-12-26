import AppKit
import Testing
@testable import TerminalPrototype

/// If the main thread gets stuck, these tests never end.
@Suite(.serialized)
struct ClosedTerminalTests {
    nonisolated private static let titles = "while :; do printf '\\033]0;title %d\\007%0200d' $((i+=1)) $i; done"
    nonisolated private static let bells = "while :; do printf '\\a\\a\\a\\a\\a\\a\\a\\a'; done"
    nonisolated private static let binary = "cat /dev/urandom"

    /// With its own engine, so the flood does not reach the other tests.
    private let engine = TerminalEngine()

    @Test(arguments: [titles, bells, binary, "sleep 60"])
    func aBusyTerminalClosesAndIsFreed(script: String) async throws {
        for _ in 0 ..< 3 {
            weak var view: NSView?
            var shell: pid_t = 0
            try await run(script) { session in
                view = session.view
                shell = try self.shell(of: session)
                #expect(isRunning(shell))
            }
            try await wait { view == nil }
            #expect(view == nil)
            #expect(!isRunning(shell))
        }
    }

    @Test(arguments: [titles, bells, binary])
    func aSearchEndsWhileProgramsAreBusy(script: String) async throws {
        try await run(script) { busy in
            try await run("sleep 60") { quiet in
                for session in [quiet, busy, quiet, busy] {
                    session.search.open()
                    session.search.change(to: "a")
                    try await Task.sleep(for: .milliseconds(100))
                    session.search.change(to: "")
                    session.search.change(to: "b")
                    try await Task.sleep(for: .milliseconds(100))
                    session.search.close()
                }
            }
        }
    }

    /// Animations of macOS can take all shared threads, and they wait for the main thread.
    @Test func aSearchEndsWithoutAFreeSharedThread() async throws {
        try await run("sleep 60") { session in
            session.search.open()
            session.search.change(to: "a")
            try await Task.sleep(for: .milliseconds(100))
            let gate = DispatchSemaphore(value: 0)
            let threads = 200
            for _ in 0 ..< threads {
                DispatchQueue.global(qos: .userInteractive).async { _ = gate.wait(timeout: .now() + 3) }
            }
            try await Task.sleep(for: .milliseconds(200))
            let time = ContinuousClock().measure { session.search.close() }
            for _ in 0 ..< threads { gate.signal() }
            #expect(time < .seconds(1))
        }
    }

    @Test func aTerminalClosesWhileAnotherIsBusy() async throws {
        try await run(Self.bells) { _ in
            for _ in 0 ..< 5 {
                weak var view: NSView?
                try await run("sleep 60") { session in
                    view = session.view
                    session.search.open()
                    session.search.change(to: "a")
                }
                try await wait { view == nil }
                #expect(view == nil)
            }
        }
    }

    enum Closing: CaseIterable {
        case terminal, workspace, window
    }

    /// SwiftUI can keep a row of the sidebar, and with it the terminal, long after it is gone from the screen.
    @Test(arguments: Closing.allCases)
    func theShellEndsWhileSomethingStillHoldsTheTerminal(closing: Closing) async throws {
        let harness = try await PaneHarness(engine: engine)
        defer { harness.close() }
        let shell = try self.shell(of: harness.pane.session)
        let workspace = harness.store.active
        harness.store.addWorkspace()
        switch closing {
        case .terminal: harness.store.remove(harness.pane.id)
        case .workspace: harness.store.close(workspace)
        case .window: _ = harness.store.end()
        }
        try await wait { !isRunning(shell) }
        #expect(!isRunning(shell))
    }

    @Test func theShellGoesOnWhenItsWorkspaceMoves() async throws {
        let harness = try await PaneHarness(engine: engine)
        defer { harness.close() }
        let shell = try self.shell(of: harness.pane.session)
        harness.store.release(harness.store.active)
        try await Task.sleep(for: .milliseconds(500))
        #expect(isRunning(shell))
    }

    @Test func aTerminalThatNeverStartedIsFreedAtOnce() {
        weak var view: NSView?
        autoreleasepool {
            let session = TerminalSession(directory: "/", environment: [:])
            view = session.view
        }
        #expect(view == nil)
    }

    @Test func theShellsAreTheFirstProcessesThatTheAppStarted() {
        func entry(_ id: pid_t, parent: pid_t, terminal: dev_t, group: pid_t) -> ProcessTable.Entry {
            ProcessTable.Entry(id: id, parent: parent, terminal: terminal, started: .now, name: "", group: group)
        }
        let table = ProcessTable(entries: [
            entry(10, parent: 1, terminal: 4, group: 10),
            // Between fork and its own group it still belongs to the group of the app.
            entry(20, parent: 9, terminal: 4, group: 9),
            entry(30, parent: 9, terminal: 5, group: 30),
            entry(31, parent: 30, terminal: 5, group: 31),
            // Git and other helpers of the app have no terminal.
            entry(40, parent: 9, terminal: -1, group: 40),
        ])
        #expect(table.shells(startedBy: 9).map(\.id) == [30])
    }

    /// Runs a script in a terminal of a window, and closes it afterwards.
    private func run(_ script: String, _ body: (TerminalSession) async throws -> Void) async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let file = FileManager.default.temporaryDirectory.appending(path: "busy-\(UUID().uuidString).sh")
        try Data(script.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let session = TerminalSession(
            directory: "/", environment: [:], command: "/bin/bash \(file.path)", engine: engine
        )
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 900, height: 600), styleMask: [.borderless],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = session.view
        window.orderBack(nil)
        defer {
            window.contentView = nil
            window.close()
        }
        try await Task.sleep(for: .milliseconds(500))
        try await body(session)
    }

    private func shell(of session: TerminalSession) throws -> pid_t {
        let device = try #require(session.device.flatMap(ProcessTable.terminal(at:)))
        return try #require(ProcessTable.current().shells(startedBy: getpid()).first { $0.terminal == device }).id
    }

    private func isRunning(_ process: pid_t) -> Bool {
        kill(process, 0) == 0 || errno == EPERM
    }

    private func wait(for condition: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(20)
        while !condition(), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
    }
}
