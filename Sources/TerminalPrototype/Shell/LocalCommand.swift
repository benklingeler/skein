import Foundation

/// Runs a program of the user in the background and collects what it prints.
nonisolated enum LocalCommand {
    struct Result: Sendable {
        let status: Int32
        let output: String
        let errors: String
    }

    enum Failure: Error, Equatable {
        case noStart(String)
        case tooSlow
    }

    /// Where a program is in the PATH of the shell.
    static func find(_ name: String, in path: String) -> URL? {
        path.split(separator: ":")
            .map { URL(filePath: String($0)).appending(path: name) }
            .first { file in
                var isFolder: ObjCBool = false
                return FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder) && !isFolder.boolValue
                    && FileManager.default.isExecutableFile(atPath: file.path)
            }
    }

    static func run(
        _ program: URL, _ arguments: [String], input: String = "", environment: [String: String],
        folder: URL = FileManager.default.temporaryDirectory, timeout: Duration
    ) async throws -> Result {
        let process = Process()
        process.executableURL = program
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = folder
        let (output, errors, entry) = (Pipe(), Pipe(), Pipe())
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = entry

        let ended = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in ended.continuation.finish() }
        do { try process.run() } catch { throw Failure.noStart(error.localizedDescription) }
        // A program that does not read its input closes the pipe, which must not end the app.
        _ = fcntl(entry.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try? entry.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        try? entry.fileHandleForWriting.close()

        let id = process.processIdentifier
        let reading = Task.detached { (output.fileHandleForReading.readDataToEndOfFile()) }
        let readingErrors = Task.detached { (errors.fileHandleForReading.readDataToEndOfFile()) }
        let clock = Task {
            try await Task.sleep(for: timeout)
            kill(id, SIGTERM)
            try? await Task.sleep(for: .seconds(1))
            kill(id, SIGKILL)
            return true
        }
        await withTaskCancellationHandler {
            for await _ in ended.stream {}
        } onCancel: {
            kill(id, SIGTERM)
        }
        let isLate = process.terminationReason == .uncaughtSignal
        clock.cancel()
        try Task.checkCancellation()
        if isLate { throw Failure.tooSlow }
        return Result(
            status: process.terminationStatus, output: String(decoding: await reading.value, as: UTF8.self),
            errors: String(decoding: await readingErrors.value, as: UTF8.self)
        )
    }
}
