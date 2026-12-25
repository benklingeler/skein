import Foundation
import SkeinLink

func openApp() throws {
    let program = Bundle.main.executableURL?.resolvingSymlinksInPath()
    // Skein.app/Contents/MacOS/sk
    let app = program?.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let open = Process()
    open.executableURL = URL(filePath: "/usr/bin/open")
    open.arguments = if let app, app.pathExtension == "app" {
        [app.path(percentEncoded: false)]
    } else {
        ["-b", Connection.bundleIdentifier]
    }
    try open.run()
    open.waitUntilExit()
    if open.terminationStatus != 0 { throw Command.Failure(description: "Skein could not be opened") }
}

do {
    let command = try Command(
        Array(CommandLine.arguments.dropFirst()), in: FileManager.default.currentDirectoryPath
    )
    switch command {
    case .help: print(Command.usage)
    case let .open(request): try await request.send(openApp: openApp)
    case let .tell(message):
        guard let link = PaneLink() else { throw Command.Failure(description: "this is not a Skein terminal") }
        try await link.send(message)
    case .hook:
        await PaneLink()?.forward(hook: FileHandle.standardInput.readDataToEndOfFile())
    }
} catch {
    FileHandle.standardError.write(Data("sk: \(error)\n".utf8))
    exit(1)
}
