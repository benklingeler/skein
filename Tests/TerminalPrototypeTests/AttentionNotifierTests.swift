import Foundation
import SkeinLink
import Testing
@testable import TerminalPrototype

struct AttentionNotifierTests {
    private final class FakePresenter: NoticePresenter {
        var shown: [Notice] = []
        var withdrawn: [UUID] = []
        var badges: [Int] = []
        var permissionRequests = 0
        var bounces = 0

        func askForPermission() { permissionRequests += 1 }
        func show(_ notice: Notice) { shown.append(notice) }
        func withdraw(_ pane: UUID) { withdrawn.append(pane) }
        func setBadge(_ count: Int) { badges.append(count) }
        func bounce() { bounces += 1 }
    }

    private let file = FileManager.default.temporaryDirectory
        .appending(path: "terminal-notices-\(UUID().uuidString)")
        .appending(path: "workspaces.json")
    private let session = UUID()
    private let delay = Duration.milliseconds(20)

    private func makeStore() throws -> (store: WorkspaceStore, pane: Pane) {
        let store = WorkspaceStore(file: file) { _, directory, _ in
            TerminalSession(directory: directory, environment: [:])
        }
        store.open(store.active)
        store.isWindowActive = false
        return (store, try #require(store.active.focusedPane))
    }

    private func send(
        _ name: HookEvent.Name, to pane: Pane, in store: WorkspaceStore, tool: String? = nil, error: String? = nil
    ) {
        var event = HookEvent(name: name.rawValue, sessionID: session.uuidString.lowercased())
        event.toolName = tool
        event.error = error
        store.received(event, for: pane.id)
    }

    private func wait(until isDone: () -> Bool) async throws {
        // Generous, as the other suites start shells and draw at the same time.
        let deadline = ContinuousClock.now + .seconds(10)
        while !isDone(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(isDone())
    }

    /// Long enough for a notice that must not come.
    private func pause() async throws {
        try await Task.sleep(for: .milliseconds(100))
    }

    @Test func aPasswordIsARequestUntilItIsTyped() async throws {
        let (store, pane) = try makeStore()
        let presenter = FakePresenter()
        let notifier = AttentionNotifier(stores: { [store] }, presenter: presenter, delay: delay)
        defer { withExtendedLifetime(notifier) {} }
        pane.titleChanged(to: "make install")

        // The watch looks again and again.
        for _ in 0 ..< 3 { pane.passwordAsked("Password:") }
        try await wait { !presenter.shown.isEmpty }
        try await pause()
        #expect(presenter.shown == [Notice(
            pane: pane.id, title: "make install", subtitle: store.active.name, body: "Asks for a password\nPassword:",
            playsSound: true
        )])
        #expect(presenter.badges == [1])
        #expect(pane.isStuck)
        store.addTab()
        #expect(store.nextWaiting()?.pane === pane)

        pane.passwordAsked(nil)
        try await wait { presenter.badges == [1, 0] }
        #expect(presenter.withdrawn == [pane.id])
        #expect(!pane.isStuck)
    }

    @Test func aPasswordOverAnAgentLeavesItsStatusAlone() throws {
        let (store, pane) = try makeStore()
        send(.userPromptSubmit, to: pane, in: store)
        pane.passwordAsked("Password:")
        #expect(pane.statusText() == "Asks for a password")
        pane.passwordAsked(nil)
        #expect(pane.statusText() == "Working")
    }

    @Test func aWaitingPaneGivesOneNoticeAndABadge() async throws {
        let (store, pane) = try makeStore()
        let presenter = FakePresenter()
        let notifier = AttentionNotifier(stores: { [store] },presenter: presenter, delay: delay)
        defer { withExtendedLifetime(notifier) {} }
        pane.titleChanged(to: "Fix the build")

        send(.permissionRequest, to: pane, in: store, tool: "Bash")
        try await wait { !presenter.shown.isEmpty }
        try await pause()

        #expect(presenter.shown == [Notice(
            pane: pane.id, title: "Fix the build", subtitle: store.active.name, body: "Allow Bash?", playsSound: true
        )])
        #expect(presenter.badges == [1])
        #expect(presenter.withdrawn.isEmpty)
    }

    @Test func theWindowInFrontGivesOnlyTheBadge() async throws {
        let (store, pane) = try makeStore()
        store.isWindowActive = true
        store.addTab()
        let presenter = FakePresenter()
        let notifier = AttentionNotifier(stores: { [store] },presenter: presenter, delay: delay)
        defer { withExtendedLifetime(notifier) {} }

        // The first pane is behind the new tab, so it does not count as seen.
        send(.permissionRequest, to: pane, in: store, tool: "Bash")
        try await wait { presenter.badges == [1] }
        try await pause()

        #expect(presenter.shown.isEmpty)
    }

    @Test func aRequestAnsweredAtOnceGivesNoNotice() async throws {
        let (store, pane) = try makeStore()
        let presenter = FakePresenter()
        let notifier = AttentionNotifier(stores: { [store] },presenter: presenter, delay: .milliseconds(300))
        defer { withExtendedLifetime(notifier) {} }

        send(.permissionRequest, to: pane, in: store, tool: "Bash")
        try await wait { presenter.badges == [1] }
        send(.postToolUse, to: pane, in: store, tool: "Bash")
        try await wait { presenter.badges == [1, 0] }
        try await Task.sleep(for: .milliseconds(500))

        #expect(presenter.shown.isEmpty)
        #expect(presenter.withdrawn.isEmpty)
    }

    @Test func anAnswerWithdrawsTheNoticeAndTheNextRequestGivesANewOne() async throws {
        let (store, pane) = try makeStore()
        let presenter = FakePresenter()
        let notifier = AttentionNotifier(stores: { [store] },presenter: presenter, delay: delay)
        defer { withExtendedLifetime(notifier) {} }

        send(.permissionRequest, to: pane, in: store, tool: "Bash")
        try await wait { presenter.shown.count == 1 }
        send(.postToolUse, to: pane, in: store, tool: "Bash")
        try await wait { presenter.withdrawn == [pane.id] }
        send(.permissionRequest, to: pane, in: store, tool: "Bash")
        try await wait { presenter.shown.count == 2 }

        #expect(presenter.badges == [1, 0, 1])
    }

    @Test(arguments: [
        (HookEvent.Name.stop, "Finished", false),
        (HookEvent.Name.stopFailure, "Server error", true),
    ])
    func onlyAStuckSessionPlaysASound(name: HookEvent.Name, body: String, playsSound: Bool) async throws {
        let (store, pane) = try makeStore()
        let presenter = FakePresenter()
        let notifier = AttentionNotifier(stores: { [store] },presenter: presenter, delay: delay)
        defer { withExtendedLifetime(notifier) {} }

        send(name, to: pane, in: store, error: "server_error")
        try await wait { !presenter.shown.isEmpty }

        #expect(presenter.shown.map(\.body) == [body])
        #expect(presenter.shown.map(\.playsSound) == [playsSound])
    }

    @Test func closingThePaneClearsTheBadgeAndTheNotice() async throws {
        let (store, pane) = try makeStore()
        store.addTab()
        let presenter = FakePresenter()
        let notifier = AttentionNotifier(stores: { [store] },presenter: presenter, delay: delay)
        defer { withExtendedLifetime(notifier) {} }

        send(.permissionRequest, to: pane, in: store, tool: "Bash")
        try await wait { !presenter.shown.isEmpty }
        store.active.remove(pane.id)
        try await wait { presenter.withdrawn == [pane.id] }

        #expect(presenter.badges == [1, 0])
    }

    @Test func permissionIsAskedOnceForTheFirstSession() async throws {
        let (store, pane) = try makeStore()
        store.addTab()
        let second = try #require(store.active.focusedPane)
        let presenter = FakePresenter()
        let notifier = AttentionNotifier(stores: { [store] },presenter: presenter, delay: delay)
        defer { withExtendedLifetime(notifier) {} }
        #expect(presenter.permissionRequests == 0)

        send(.sessionStart, to: pane, in: store)
        try await wait { presenter.permissionRequests == 1 }
        send(.permissionRequest, to: second, in: store, tool: "Bash")
        try await wait { presenter.badges == [1] }

        #expect(presenter.permissionRequests == 1)
    }

    @Test func aProgramNoticeStaysUntilTheWindowComesBack() async throws {
        let (store, pane) = try makeStore()
        let presenter = FakePresenter()
        let notifier = AttentionNotifier(stores: { [store] },presenter: presenter, delay: delay)

        notifier.programNotified(pane, title: "", body: "Build done")
        pane.titleChanged(to: "make")
        store.addTab()
        try await pause()

        #expect(presenter.shown == [Notice(
            pane: pane.id, title: store.active.folder.abbreviatingHome, subtitle: store.active.name,
            body: "Build done", playsSound: false
        )])
        #expect(presenter.withdrawn.isEmpty)

        store.isWindowActive = true
        notifier.windowBecameActive()
        #expect(presenter.withdrawn == [pane.id])
    }

    @Test func aProgramNoticeIsIgnoredWithASessionOrTheWindowInFront() throws {
        let (store, pane) = try makeStore()
        let presenter = FakePresenter()
        let notifier = AttentionNotifier(stores: { [store] },presenter: presenter, delay: delay)

        store.isWindowActive = true
        notifier.programNotified(pane, title: "make", body: "Build done")
        store.isWindowActive = false
        send(.sessionStart, to: pane, in: store)
        notifier.programNotified(pane, title: "Claude Code", body: "Waiting for you")

        #expect(presenter.shown.isEmpty)
    }

    @Test func theNoticeSaysWhatItIsAbout() async throws {
        let (store, pane) = try makeStore()
        let presenter = FakePresenter()
        let notifier = AttentionNotifier(stores: { [store] },presenter: presenter, delay: delay)
        defer { withExtendedLifetime(notifier) {} }

        var request = HookEvent(name: HookEvent.Name.permissionRequest.rawValue, sessionID: "s")
        request.toolName = "Bash"
        request.toolInput = .init(command: "git push\necho done")
        store.received(request, for: pane.id)
        try await wait { presenter.shown.map(\.body) == ["Allow Bash?\ngit push"] }

        var stop = HookEvent(name: HookEvent.Name.stop.rawValue, sessionID: "s")
        stop.lastAnswer = "## Result\n\nThe **login** works again."
        store.received(stop, for: pane.id)
        try await wait { presenter.shown.last?.body == "Finished\nThe login works again." }
    }

    @Test func skNotifiesWhileClaudeWorksUnlessThePaneIsInFront() async throws {
        let (store, pane) = try makeStore()
        let presenter = FakePresenter()
        let notifier = AttentionNotifier(stores: { [store] },presenter: presenter, delay: delay)
        store.onNotify = { notifier.notified($0, text: $1) }

        send(.userPromptSubmit, to: pane, in: store)
        store.received(.notify("It is live"), for: pane.id)
        #expect(presenter.permissionRequests == 1)
        #expect(presenter.shown.map(\.body) == ["It is live"])

        store.isWindowActive = true
        notifier.windowBecameActive()
        #expect(presenter.withdrawn == [pane.id])
        store.received(.notify("Nobody has to hear this"), for: pane.id)
        #expect(presenter.shown.count == 1)

        store.addTab()
        store.received(.notify("From the background"), for: pane.id)
        #expect(presenter.shown.map(\.body) == ["It is live", "From the background"])
    }

    @Test func aLongCommandTellsWhenItEnds() throws {
        let (store, pane) = try makeStore()
        let presenter = FakePresenter()
        let notifier = AttentionNotifier(stores: { [store] },presenter: presenter, delay: delay)
        func end(_ command: String, after seconds: Double, with code: Int = 0) {
            notifier.commandEnded(pane, CommandRecord(command: command, date: .now, exitCode: code, seconds: seconds))
        }

        end("ls", after: 2)
        end("claude --continue", after: 600)
        #expect(presenter.shown.isEmpty)

        end("make all\necho done", after: 80)
        end("make test", after: 20, with: 2)
        #expect(presenter.shown.map(\.title) == ["make all", "make test"])
        #expect(presenter.shown.map(\.body) == ["Finished after 1 min, 20 sec", "Failed with exit code 2 after 20 sec"])

        store.isWindowActive = true
        end("make all", after: 80)
        store.isWindowActive = false
        pane.settings.notifiesLongCommands = false
        end("make all", after: 80)
        #expect(presenter.shown.count == 2)
    }

    @Test func theBellBouncesOnlyWithTheWindowInTheBack() throws {
        let (store, _) = try makeStore()
        let presenter = FakePresenter()
        let notifier = AttentionNotifier(stores: { [store] },presenter: presenter, delay: delay)

        notifier.bellRang()
        store.isWindowActive = true
        notifier.bellRang()

        #expect(presenter.bounces == 1)
        #expect(presenter.shown.isEmpty)
    }
}
