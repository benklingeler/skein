import Foundation
import SkeinLink

/// The app that this command is part of: Skein.app/Contents/MacOS/sk
let app: URL? = {
    let program = Bundle.main.executableURL?.resolvingSymlinksInPath()
    let app = program?.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return app?.pathExtension == "app" ? app : nil
}()

func openApp() throws {
    let open = Process()
    open.executableURL = URL(filePath: "/usr/bin/open")
    open.arguments = app.map { [$0.path(percentEncoded: false)] } ?? ["-b", Connection.bundleIdentifier]
    try open.run()
    open.waitUntilExit()
    if open.terminationStatus != 0 { throw Command.Failure(description: "Skein could not be opened") }
}

func installer() throws -> Installer {
    guard let app, Bundle(url: app)?.bundleIdentifier == Connection.bundleIdentifier else {
        throw Command.Failure(description: "only the sk command inside Skein.app can do this")
    }
    return Installer(app: app) { print($0) }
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
    case let .hook(agent):
        await PaneLink()?.forward(hook: FileHandle.standardInput.readDataToEndOfFile(), of: agent)
    case .shell:
        let environment = ProcessInfo.processInfo.environment
        let message = await ProgramCompletion.extend(
            FileHandle.standardInput.readDataToEndOfFile(), alias: environment["TERMINAL_ALIAS"] ?? "",
            isCobra: environment["TERMINAL_QUERY"] == "cobra"
        )
        let answer = await PaneLink()?.forward(shell: message)
        FileHandle.standardOutput.write(answer ?? Data())
    case let .install(agents): try installer().install(for: agents)
    case let .uninstall(agents): try installer().uninstall(for: agents)
    }
} catch {
    FileHandle.standardError.write(Data("sk: \(error)\n".utf8))
    exit(1)
}
