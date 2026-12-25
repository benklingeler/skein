import AppKit
import UniformTypeIdentifiers

/// What other apps hand to a terminal: ssh links and .command files.
enum DefaultTerminal {
    private static let scheme = "ssh"
    private static let script = UTType("com.apple.terminal.shell-script")

    /// The name of the app that opens them now.
    static var name: String? {
        app.map { FileManager.default.displayName(atPath: $0.path(percentEncoded: false)) }
    }

    static var isThisApp: Bool { app?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL }

    private static var app: URL? {
        URL(string: "\(scheme)://localhost").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    }

    /// macOS asks the user before it changes this.
    static func becomeThisApp() async throws {
        let app = Bundle.main.bundleURL
        try await NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: scheme)
        if let script { try await NSWorkspace.shared.setDefaultApplication(at: app, toOpen: script) }
    }
}
