import AppKit
import Carbon.HIToolbox
import Testing
@testable import Skein

/// What other apps hand over, and the keys that work in them.
struct OtherAppsTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "terminal-other-\(UUID().uuidString)")

    private func makeStore(starts: ((String, StartCommand?) -> Void)? = nil) -> WorkspaceStore {
        WorkspaceStore(file: folder.appending(path: "workspaces.json")) { _, directory, start in
            starts?(directory, start)
            return TerminalSession(directory: directory, environment: [:])
        }
    }

    private func command(_ link: String) -> String? {
        URL(string: link).flatMap { SSHAddress($0) }?.command
    }

    @Test func linksBecomeCommands() {
        #expect(command("ssh://example.com") == "ssh example.com")
        #expect(command("ssh://deploy@example.com:2222") == "ssh -p 2222 deploy@example.com")
        #expect(command("ssh://deploy@example.com/some/path") == "ssh deploy@example.com")
        #expect(command("SSH://root@[::1]") == "ssh root@::1")
    }

    @Test(arguments: [
        "ssh://-oProxyCommand=touch%20x", "ssh://-oProxyCommand@example.com", "ssh://a;ls@example.com",
        "ssh://example.com%0Als", "ssh://$(ls)@example.com", "ssh://a%20b@example.com", "https://example.com", "ssh://",
    ])
    func nothingElseGetsIntoTheCommand(link: String) {
        #expect(command(link) == nil)
    }

    @Test func filesFoldersAndLinksOpenInTabs() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var starts: [(String, StartCommand?)] = []
        let store = makeStore { starts.append(($0, $1)) }
        let link = try #require(URL(string: "ssh://example.com"))
        let script = folder.appending(path: "build.command"), notes = folder.appending(path: "notes.md")

        #expect(store.open(URL(filePath: folder.path, directoryHint: .isDirectory)))
        #expect(store.open(script))
        #expect(store.open(notes))
        #expect(store.open(link))
        #expect(!store.open(try #require(URL(string: "ssh://-x"))))
        #expect(starts.map(\.0).first == folder.path)
        #expect(starts.map(\.1) == [
            nil, .run(path: script.path), .edit(FileReference(path: notes.path)),
            .connect(try #require(SSHAddress(link))),
        ])
    }

    @Test func whatComesBeforeTheWindowWaitsForIt() {
        let items = OpenedItems()
        items.open([FileManager.default.temporaryDirectory])
        let store = makeStore()
        #expect(store.panes.isEmpty)
        items.store = store
        #expect(store.panes.count == 1)
        items.open([FileManager.default.temporaryDirectory])
        #expect(store.panes.count == 2)
    }

    @Test func theServicesOpenEachFolderOnce() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "notes.md")
        try Data().write(to: file)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.writeObjects([file as NSURL, folder as NSURL])
        var directories: [String] = []
        let store = makeStore { directory, _ in directories.append(directory) }
        let items = OpenedItems()
        items.store = store
        var error: NSString = ""
        items.openTab(pasteboard, userData: "", error: &error)
        #expect(directories == [folder.path])
        items.openWorkspace(pasteboard, userData: "", error: &error)
        #expect(store.active.folder == folder.path)
        #expect(store.workspaces.count == 2)
        #expect(error == "")
        pasteboard.clearContents()
        items.openTab(pasteboard, userData: "", error: &error)
        #expect(error == "There is no folder to open.")
    }

    @Test func theServicesInTheBundleExist() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Bundle/Info.plist")
        let info = try #require(NSDictionary(contentsOf: file))
        let services = try #require(info["NSServices"] as? [[String: Any]])
        #expect(services.count == 2)
        for service in services {
            let message = try #require(service["NSMessage"] as? String)
            #expect(OpenedItems().responds(to: Selector("\(message):userData:error:")))
        }
    }

    @Test func aScriptRunsWhateverItIsCalled() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appending(path: "Ben's $(build) \"1\".command")
        try Data("#!/bin/sh\necho done $((40 + 2))\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let harness = try await PaneHarness(start: .run(path: script.path))
        defer { harness.close() }
        try await harness.wait { harness.pane.session.text.contains("done 42") }
    }

    // MARK: - The keys

    private func press(_ key: String, code: Int, _ modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
            characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: UInt16(code)
        ))
    }

    @Test func keysAreKeptByTheirPlace() throws {
        let hotkey = try Hotkey(pressed: press(" ", code: kVK_Space, [.control, .option, .shift]))
        #expect(hotkey.shortcut.symbols == "⌃⌥⇧Space")
        #expect(hotkey.keyCode == 49)
        #expect(hotkey.carbonModifiers == UInt32(controlKey | optionKey | shiftKey))
        #expect(Hotkey(hotkey.text) == hotkey)
        #expect(Hotkey("") == nil)
        #expect(Hotkey("space control+x") == nil)
    }

    @Test func arrowsAndFunctionKeysHaveNames() throws {
        let down = try Hotkey(pressed: press("\u{F701}", code: kVK_DownArrow, [.control, .option, .function]))
        #expect(down.shortcut.symbols == "⌃⌥↓")
        let f19 = try Hotkey(pressed: press("\u{F716}", code: kVK_F19, [.control, .command, .function]))
        #expect(f19.shortcut.symbols == "⌃⌘F19")
        let one = try Hotkey(pressed: press("!", code: kVK_ANSI_1, [.control, .shift]))
        #expect(one.shortcut.symbols == "⌃⇧1")
    }

    @Test func aKeyThatTypesIsRefused() throws {
        #expect(throws: Hotkey.Refusal.needsModifier) { try Hotkey(pressed: press("t", code: kVK_ANSI_T, .shift)) }
    }

    @Test func theKeysRegisterAndGoAway() {
        // Keys that nobody uses, for the moment of this test.
        let keys = Hotkey(keyCode: UInt16(kVK_F19), shortcut: Shortcut(key: "x", modifiers: [.control, .option, .shift, .command]))
        var presses = 0
        let hotkey = GlobalHotkey { presses += 1 }
        hotkey.keys = keys
        #expect(hotkey.isRegistered)
        // What macOS sends for them.
        var event: EventRef?
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
        SendEventToEventTarget(event, GetEventDispatcherTarget())
        ReleaseEvent(event)
        #expect(presses == 1)
        hotkey.keys = nil
        #expect(!hotkey.isRegistered)
    }

    @Test func theSettingKeepsTheKeys() throws {
        let name = "terminal-other-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { UserDefaults.standard.removePersistentDomain(forName: name) }
        #expect(AppSettings(defaults: defaults).hotkey == nil)
        AppSettings(defaults: defaults).hotkey = "49 control+option+ "
        #expect(AppSettings(defaults: defaults).hotkey == "49 control+option+ ")
    }
}
