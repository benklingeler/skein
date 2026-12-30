import AppKit
import SkeinLink
import UniformTypeIdentifiers

/// What a new terminal runs once its shell is ready.
enum StartCommand: Equatable {
    case resume(AgentSession)
    case edit(FileReference)
    /// Runs "sk install" where its output can be read, and with the PATH of the user's shell.
    case install
    case connect(SSHAddress)
    /// Runs a file that the user opened, such as one that ends in .command.
    case run(path: String)
    /// A line from a layout, for the shell as the user wrote it.
    case command(String)
}

/// A session that its agent can continue.
struct AgentSession: Equatable {
    let agent: Agent
    let id: UUID
}

/// An existing file and the line to show.
struct FileReference: Equatable {
    let path: String
    let line: Int?

    init(path: String, line: Int? = nil) {
        self.path = path
        self.line = line
    }

    /// Understands "src/main.swift", "~/notes.md:12", "/tmp/a.txt:12:5" and file links.
    init?(_ text: String, in directory: String) {
        let text = text.hasPrefix("file://") ? URL(string: text)?.path(percentEncoded: false) ?? text : text
        if let file = Self.existingFile(text, in: directory) {
            self.init(path: file)
            return
        }
        guard let match = text.firstMatch(of: /^(.+?):(\d+)(?::\d+)?:?$/),
              let file = Self.existingFile(String(match.1), in: directory)
        else { return nil }
        self.init(path: file, line: Int(match.2))
    }

    private static func existingFile(_ path: String, in directory: String) -> String? {
        let expanded = (path as NSString).expandingTildeInPath
        let url = URL(filePath: expanded, relativeTo: URL(filePath: directory, directoryHint: .isDirectory))
        let file = url.standardizedFileURL.path(percentEncoded: false)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file, isDirectory: &isDirectory), !isDirectory.boolValue
        else { return nil }
        return file
    }

    /// Pictures, PDFs, audio and video make no sense in a terminal editor.
    func openInDefaultApp() -> Bool {
        guard let type = UTType(filenameExtension: (path as NSString).pathExtension),
              [UTType.image, .pdf, .audiovisualContent].contains(where: type.conforms),
              !type.conforms(to: .text)
        else { return false }
        return NSWorkspace.shared.open(URL(filePath: path))
    }
}
