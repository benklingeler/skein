import Foundation
import SkeinLink

/// An HTTP request from an agent's hook or the sk command, parsed from the bytes received so far.
nonisolated struct HookRequest: Equatable, Sendable {
    static let paneHeader = PaneLink.paneHeader
    static let tokenHeader = Connection.tokenHeader

    enum Progress: Equatable, Sendable {
        case incomplete
        case invalid
        case complete(HookRequest)
    }

    let path: String
    let pane: UUID?
    let token: String?
    /// Nil for an agent that this version does not know.
    let agent: Agent?
    let body: Data

    static func parse(_ data: Data) -> Progress {
        guard let separator = data.firstRange(of: Data("\r\n\r\n".utf8)) else {
            return data.count > 65536 ? .invalid : .incomplete
        }
        guard let head = String(data: data[data.startIndex ..< separator.lowerBound], encoding: .utf8) else {
            return .invalid
        }
        let lines = head.components(separatedBy: "\r\n")
        let start = lines[0].split(separator: " ")
        guard start.count == 3, start[0] == "POST" else { return .invalid }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { return .invalid }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...]
                .trimmingCharacters(in: .whitespaces)
        }
        guard let length = headers["content-length"].flatMap(Int.init), length >= 0 else { return .invalid }

        let received = data[separator.upperBound...]
        guard received.count >= length else { return .incomplete }
        return .complete(HookRequest(
            path: String(start[1]),
            pane: headers[paneHeader].flatMap(UUID.init(uuidString:)),
            token: headers[tokenHeader],
            agent: headers[PaneLink.agentHeader].map(Agent.init(rawValue:)) ?? .claude,
            body: Data(received.prefix(length))
        ))
    }
}
