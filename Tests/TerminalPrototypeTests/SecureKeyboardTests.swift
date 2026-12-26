import AppKit
import Testing
@testable import TerminalPrototype

@Suite(.serialized)
struct SecureKeyboardTests {
    /// Never the real switch, which counts for the whole Mac.
    private final class Mac {
        var calls: [Bool] = []
        var hasPassword = false
        lazy var keyboard = SecureKeyboard(
            isInFront: true, turn: { [unowned self] in calls.append($0); return noErr },
            asksForPassword: { [unowned self] in hasPassword }
        )
    }

    @Test func aPasswordTurnsItOnUntilItIsTyped() async throws {
        let mac = Mac()
        #expect(!mac.keyboard.isOn)
        mac.hasPassword = true
        try await wait { mac.keyboard.isOn }
        mac.hasPassword = false
        try await wait { !mac.keyboard.isOn }
        #expect(mac.calls == [true, false])
    }

    @Test func itIsOffWhileAnotherAppIsInFront() async throws {
        let mac = Mac()
        mac.hasPassword = true
        try await wait { mac.keyboard.isOn }
        mac.keyboard.appChanged(isInFront: false)
        #expect(!mac.keyboard.isOn)
        try await Task.sleep(for: .milliseconds(500))
        #expect(!mac.keyboard.isOn)
        mac.keyboard.appChanged(isInFront: true)
        #expect(mac.keyboard.isOn)
        #expect(mac.calls == [true, false, true])
    }

    @Test func theUserCanKeepItOn() async throws {
        let mac = Mac()
        mac.keyboard.isWanted = true
        mac.hasPassword = true
        try await Task.sleep(for: .milliseconds(500))
        mac.hasPassword = false
        try await Task.sleep(for: .milliseconds(500))
        #expect(mac.keyboard.isOn)
        mac.keyboard.isWanted = false
        #expect(mac.calls == [true, false])
    }

    @Test(arguments: ["read -s secret", "stty -echo; read secret; stty echo"])
    func aProgramThatHidesALineAsksForAPassword(script: String) async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        try await harness.wait { harness.isEditingLine }
        #expect(!harness.pane.session.asksForPassword, "at the prompt")
        harness.type("cat")
        harness.press(.return)
        try await harness.wait { !harness.isEditingLine }
        try await Task.sleep(for: .milliseconds(200))
        #expect(!harness.pane.session.asksForPassword, "in a program that shows the line")
        harness.press(.endOfInput)
        try await harness.wait { harness.isEditingLine }

        harness.type("bash -c '\(script)'")
        harness.press(.return)
        try await harness.wait { harness.pane.session.asksForPassword }
        harness.type("letters")
        harness.press(.return)
        try await harness.wait { harness.isEditingLine }
        #expect(!harness.pane.session.asksForPassword, "after the password")
    }

    @Test func aPasswordCountsAsWaitingWhileTheUserLooksAway() async throws {
        let harness = try await PaneHarness()
        defer { harness.close() }
        let watch = PasswordWatch { [harness.store] }
        try await harness.wait { harness.isEditingLine }
        harness.store.isWindowActive = false
        // Hides the keys without asking for anything.
        harness.type("bash -c 'stty -echo; echo Installing; sleep 1; read -s -p \"Password: \" secret'")
        harness.press(.return)
        try await harness.wait { harness.pane.session.text.contains("\nInstalling") }
        watch.check()
        #expect(harness.pane.session.asksForPassword)
        #expect(harness.pane.status == nil)

        try await harness.wait { harness.pane.status?.phase == .waiting(.password) }
        #expect(harness.pane.status?.detail == "Password:")
        harness.store.isWindowActive = true
        watch.check()
        #expect(harness.pane.status == nil, "the user sees it")
        harness.store.isWindowActive = false
        watch.check()
        #expect(harness.pane.isStuck)

        harness.type("letters")
        harness.press(.return)
        try await harness.wait { harness.isEditingLine && harness.pane.status == nil }
    }

    private func wait(for condition: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }
}
