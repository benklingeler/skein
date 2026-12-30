import Foundation
import Network
import SkeinLink

/// Receives the hook events of the agents and the requests of the sk command, on this Mac only. Both need the token.
nonisolated final class HookServer: Sendable {
    typealias Handler = @MainActor @Sendable (UUID, HookEvent) -> Void
    typealias OpenHandler = @MainActor @Sendable (OpenRequest) -> Void
    typealias MessageHandler = @MainActor @Sendable (UUID, PaneMessage) -> Void
    /// Returns the answer to the shell, which is empty for most messages.
    typealias ShellHandler = @MainActor @Sendable (UUID, ShellMessage) -> String

    let token = UUID().uuidString
    private let listener: NWListener
    private let queue = DispatchQueue(label: "hook-server", qos: .utility)
    private let handler: Handler
    private let open: OpenHandler
    private let message: MessageHandler
    private let shell: ShellHandler
    private static let maximumRequestSize = 64 * 1024 * 1024

    init(
        open: @escaping OpenHandler = { _ in }, message: @escaping MessageHandler = { _, _ in },
        shell: @escaping ShellHandler = { _, _ in "" }, handler: @escaping Handler
    ) throws {
        self.open = open
        self.message = message
        self.shell = shell
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
        self.handler = handler
    }

    /// Starts listening and returns the port.
    func start() async throws -> UInt16 {
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        return try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: listener.port?.rawValue ?? 0)
                case let .failed(error):
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener.cancel()
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isDone, error in
            guard let self else { return connection.cancel() }
            let buffer = buffer + (data ?? Data())
            switch HookRequest.parse(buffer) {
            case let .complete(request):
                if request.token == token, let pane = request.pane, request.path == ShellMessage.path {
                    answer(request.body, from: pane, on: connection)
                } else {
                    respond(accepts(request) ? "204 No Content" : "403 Forbidden", on: connection)
                }
            case .invalid:
                respond("400 Bad Request", on: connection)
            case .incomplete where isDone || error != nil || buffer.count > Self.maximumRequestSize:
                connection.cancel()
            case .incomplete:
                receive(on: connection, buffer: buffer)
            }
        }
    }

    private func accepts(_ request: HookRequest) -> Bool {
        guard request.token == token else { return false }
        if request.path == Connection.path {
            guard let wanted = try? JSONDecoder().decode(OpenRequest.self, from: request.body) else { return false }
            Task { @MainActor [open] in open(wanted) }
            return true
        }
        guard let pane = request.pane else { return false }
        if request.path == PaneLink.messagePath {
            guard let text = try? JSONDecoder().decode(PaneMessage.self, from: request.body) else { return false }
            Task { @MainActor [message] in message(pane, text) }
            return true
        }
        guard let agent = request.agent else { return false }
        do {
            guard let event = try agent.event(from: request.body) else { return true }
            Task { @MainActor [handler] in handler(pane, event) }
            return true
        } catch {
            return false
        }
    }

    /// Only a shell that told its line gets more than a receipt, so no other one waits for the app.
    private func answer(_ body: Data, from pane: UUID, on connection: NWConnection) {
        guard let message = ShellMessage(body) else { return respond("403 Forbidden", on: connection) }
        guard case .line = message else {
            Task { @MainActor [shell] in _ = shell(pane, message) }
            return respond("204 No Content", on: connection)
        }
        Task { @MainActor [shell] in
            let answer = shell(pane, message)
            respond(answer.isEmpty ? "204 No Content" : "200 OK", answer, on: connection)
        }
    }

    private func respond(_ status: String, _ body: String = "", on connection: NWConnection) {
        let head = "HTTP/1.1 \(status)\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data((head + body).utf8), completion: .contentProcessed { _ in connection.cancel() })
    }
}
