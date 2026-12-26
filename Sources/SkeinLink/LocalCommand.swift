import Foundation
import Synchronization

/// Runs a program of the user in the background and collects what it prints.
public enum LocalCommand {
    public struct Result: Sendable {
        public let status: Int32
        public let output: String
        public let errors: String
    }

    public enum Failure: Error, Equatable {
        case noStart(String)
        case tooSlow
    }

    /// Where a program is in the PATH of the shell.
    public static func find(_ name: String, in path: String) -> URL? {
        path.split(separator: ":")
            .map { URL(filePath: String($0)).appending(path: name) }
            .first { file in
                var isFolder: ObjCBool = false
                return FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder) && !isFolder.boolValue
                    && FileManager.default.isExecutableFile(atPath: file.path)
            }
    }

    /// "said" gets what the program writes to its errors while it runs. Some report their progress there.
    public static func run(
        _ program: URL, _ arguments: [String], input: String = "", environment: [String: String],
        folder: URL = FileManager.default.temporaryDirectory, timeout: Duration,
        said: (@Sendable (String) -> Void)? = nil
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
        let (outputReader, errorReader) = (PipeReader(output), PipeReader(errors, said: said))
        // A program that does not read its input closes the pipe, which must not end the app.
        _ = fcntl(entry.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try? entry.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        try? entry.fileHandleForWriting.close()

        let id = process.processIdentifier
        let start = ContinuousClock.now
        let clock = Task {
            try await Task.sleep(for: timeout)
            kill(id, SIGTERM)
            try await Task.sleep(for: .seconds(1))
            kill(id, SIGKILL)
        }
        // A task of its own, because the stream ends at once for one that is cancelled. The program can need longer.
        let end = Task { for await _ in ended.stream {} }
        await withTaskCancellationHandler {
            await end.value
        } onCancel: {
            kill(id, SIGTERM)
        }
        // A program can also crash on its own.
        let isLate = process.terminationReason == .uncaughtSignal && .now - start >= timeout
        clock.cancel()
        try Task.checkCancellation()
        if isLate { throw Failure.tooSlow }
        return Result(status: process.terminationStatus, output: await outputReader.text(), errors: await errorReader.text())
    }
}

/// Collects what comes out of a pipe. No thread waits for it, so many programs can run at the same time.
private final class PipeReader: Sendable {
    private let pipe: Pipe
    private let data = Mutex(Data())
    private let ended = AsyncStream<Void>.makeStream()

    init(_ pipe: Pipe, said: (@Sendable (String) -> Void)? = nil) {
        self.pipe = pipe
        pipe.fileHandleForReading.readabilityHandler = { [self] file in
            let part = file.availableData
            guard !part.isEmpty else {
                file.readabilityHandler = nil
                return ended.continuation.finish()
            }
            data.withLock { $0.append(part) }
            said?(String(decoding: part, as: UTF8.self))
        }
    }

    /// Everything until the end. A program can leave another one behind that keeps the pipe open for good, so this
    /// waits only a moment for it.
    func text() async -> String {
        let limit = Task { [ended] in
            try await Task.sleep(for: .seconds(2))
            ended.continuation.finish()
        }
        for await _ in ended.stream {}
        limit.cancel()
        pipe.fileHandleForReading.readabilityHandler = nil
        return data.withLock { String(decoding: $0, as: UTF8.self) }
    }
}
