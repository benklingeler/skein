import Foundation
import Synchronization
@testable import TerminalPrototype

/// Answers like the web API of a host, so that no test asks a real one.
nonisolated final class FakeHost: Sendable {
    struct Answer: ExpressibleByStringLiteral {
        var status = 200
        var body = "{}"
        var headers: [String: String] = [:]
        /// How long the host needs for it.
        var delay: Duration = .zero

        init(_ status: Int = 200, _ body: String = "{}", _ headers: [String: String] = [:], after delay: Duration = .zero) {
            (self.status, self.body, self.headers, self.delay) = (status, body, headers, delay)
        }

        init(stringLiteral value: String) { body = value }
    }

    struct Question {
        let line: String
        let token: String
        let body: JSONValue?
    }

    private let answers: Mutex<[String: Answer]>
    private let questions = Mutex<[Question]>([])

    /// The names are like "GET user/repos?page=2", without the start of the address that all have. What stands after
    /// the question mark only has to be a part of the real question, and the longest name that fits counts.
    init(_ answers: [String: Answer] = [:]) {
        self.answers = Mutex(answers)
    }

    subscript(name: String) -> Answer? {
        get { answers.withLock { $0[name] } }
        set { answers.withLock { $0[name] = newValue } }
    }

    var asked: [Question] { questions.withLock { $0 } }
    func body(of line: String) -> JSONValue? { asked.last { $0.line.hasPrefix(line) }?.body }

    var transport: HostAPI.Transport {
        { [self] request in
            guard let url = request.url, let address = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
                throw URLError(.badURL)
            }
            let path = address.percentEncodedPath.replacing(#/^\/(api\/v[34]\/)?/#, with: "")
            let line = "\(request.httpMethod ?? "") \(path)"
            let query = address.percentEncodedQuery ?? ""
            let known = answers.withLock { $0 }
            questions.withLock {
                $0.append(Question(
                    line: line + (query.isEmpty ? "" : "?" + query),
                    token: request.value(forHTTPHeaderField: "Authorization")?.replacing("Bearer ", with: "") ?? "",
                    body: request.httpBody.flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
                ))
            }
            let name = known.keys.filter { name in
                let parts = name.split(separator: "?", maxSplits: 1)
                let wanted = parts.count > 1 ? parts[1].split(separator: "&") : []
                return parts[0] == line && Set(query.split(separator: "&")).isSuperset(of: wanted)
            }
            .max { $0.count < $1.count }
            let answer = name.flatMap { known[$0] } ?? Answer(404, #"{"message": "404 Not Found"}"#)
            if answer.delay > .zero { try await Task.sleep(for: answer.delay) }
            guard answer.status > 0 else { throw URLError(.notConnectedToInternet) }
            let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: nil, headerFields: answer.headers)
            return (Data(answer.body.utf8), response!)
        }
    }

    /// GitLab for someone who may add to all of these groups, but not to a closed one itself.
    static func gitlab(_ groups: [(path: String, name: String)], closed: Set<String> = []) -> FakeHost {
        let list = groups.enumerated().map { index, group in
            """
            {"id": \(index + 1), "name": "\(group.name)", "full_path": "\(group.path)", "visibility": "private",
             "project_creation_level": "\(closed.contains(group.path) ? "noone" : "developer")",
             "subgroup_creation_level": "maintainer"}
            """
        }
        let answer = Answer(200, "[\(list.joined(separator: ","))]")
        return FakeHost([
            "GET user": #"{"username": "ada.example", "name": "Ada Example", "email": "ada@agency.example"}"#,
            "GET personal_access_tokens/self": #"{"scopes": ["api"], "expires_at": "2099-01-31"}"#,
            "GET groups?min_access_level=30": answer, "GET groups?min_access_level=40": answer,
            "GET groups?min_access_level=50": "[]",
        ])
    }
}

nonisolated extension JSONValue {
    subscript(name: String) -> JSONValue? {
        if case let .object(object) = self { object[name] } else { nil }
    }
}
