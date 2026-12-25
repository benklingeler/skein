import Foundation

/// An HTTP request from a Claude Code hook, parsed from the bytes received so far.
nonisolated struct HookRequest: Equatable, Sendable {
    static let paneHeader = "x-terminal-pane"
    static let tokenHeader = "x-terminal-token"

    enum Progress: Equatable, Sendable {
        case incomplete
        case invalid
        case complete(HookRequest)
    }

    let pane: UUID?
    let token: String?
    let body: Data

    static func parse(_ data: Data) -> Progress {
        guard let separator = data.firstRange(of: Data("\r\n\r\n".utf8)) else {
            return data.count > 65536 ? .invalid : .incomplete
        }
        guard let head = String(data: data[data.startIndex ..< separator.lowerBound], encoding: .utf8) else {
            return .invalid
        }
        let lines = head.components(separatedBy: "\r\n")
        guard lines[0].hasPrefix("POST ") else { return .invalid }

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
            pane: headers[paneHeader].flatMap(UUID.init(uuidString:)),
            token: headers[tokenHeader],
            body: Data(received.prefix(length))
        ))
    }
}
