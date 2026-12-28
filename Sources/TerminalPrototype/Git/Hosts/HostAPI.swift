import Foundation

/// Why a host did not do what the app asked for.
nonisolated enum HostFailure: Error, Equatable, Sendable {
    /// The token is wrong, or it ran out.
    case signedOut
    /// The account or its token may not do this. The host can say more.
    case forbidden(String)
    case notThere
    case taken
    case tooMany(until: Date?)
    case noConnection
    case other(String)

    func title(host: String) -> String {
        switch self {
        case .signedOut: "\(host) does not accept the token any more"
        case .forbidden: "This account may not do that"
        case .notThere: "\(host) does not know this, or this account may not see it"
        case .taken: "This name is already taken"
        case .tooMany: "\(host) wants a break after so many questions"
        case .noConnection: "No connection to \(host)"
        case let .other(reason): reason.isEmpty ? "\(host) did not say what went wrong" : "\(host): \(reason)"
        }
    }

    var advice: String? {
        switch self {
        case .signedOut: "Connect the account again in the settings."
        case let .forbidden(reason): reason.isEmpty ? nil : reason
        case .notThere, .other: nil
        case .taken: "Choose another one."
        case let .tooMany(date):
            date.map { "Try again at \($0.formatted(Date.FormatStyle(time: .shortened, locale: .interface)))." }
        case .noConnection: "Check your connection, then try again."
        }
    }
}

/// Sends the questions of the app to the web API of a host.
nonisolated struct HostAPI: Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    struct Answer {
        let data: Data
        let response: HTTPURLResponse

        func read<Value: Decodable>(_ type: Value.Type = Value.self) throws -> Value {
            do {
                return try HostAPI.decoder.decode(type, from: data)
            } catch {
                throw HostFailure.other("The answer has another form than expected")
            }
        }

        func header(_ name: String) -> String? { response.value(forHTTPHeaderField: name) }
    }

    /// Ends with a slash.
    let base: URL
    let token: String
    var headers: [String: String] = [:]
    var transport: Transport = Self.live

    func get<Value: Decodable>(_ path: String, _ query: KeyValuePairs<String, String> = [:]) async throws -> Value {
        try await answer("GET", path, query).read()
    }

    func post<Value: Decodable>(_ path: String, _ body: [String: JSONValue]) async throws -> Value {
        try await answer("POST", path, body: body).read()
    }

    func answer(
        _ method: String, _ path: String, _ query: KeyValuePairs<String, String> = [:], body: [String: JSONValue]? = nil
    ) async throws -> Answer {
        let text = query.map { "\(Self.encoded($0.key))=\(Self.encoded($0.value))" }.joined(separator: "&")
        guard let url = URL(string: path + (text.isEmpty ? "" : "?" + text), relativeTo: base) else {
            throw HostFailure.notThere
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("Skein", forHTTPHeaderField: "User-Agent")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response): (Data, HTTPURLResponse)
        do {
            (data, response) = try await transport(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw HostFailure.noConnection
        }
        if let failure = Self.failure(data, response) { throw failure }
        return Answer(data: data, response: response)
    }

    /// A part of a path or a query, such as "group%2Fproject".
    static func encoded(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    private static let allowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    // MARK: - Answers

    private static func failure(_ data: Data, _ response: HTTPURLResponse) -> HostFailure? {
        let reason = reason(in: data)
        switch response.statusCode {
        case 200 ..< 300: return nil
        case 401: return .signedOut
        case 403, 429:
            let isLimit = response.statusCode == 429 || response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0"
                || response.value(forHTTPHeaderField: "Retry-After") != nil
            guard isLimit else { return .forbidden(reason) }
            let wait = response.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
            let reset = (response.value(forHTTPHeaderField: "X-RateLimit-Reset")
                ?? response.value(forHTTPHeaderField: "RateLimit-Reset")).flatMap(TimeInterval.init)
            return .tooMany(until: wait.map { Date(timeIntervalSinceNow: $0) } ?? reset.map(Date.init(timeIntervalSince1970:)))
        case 404: return .notThere
        case 400, 409, 422:
            let isTaken = ["already been taken", "already exists"].contains { reason.contains($0) }
            return isTaken ? .taken : .other(reason)
        default: return .other(reason.isEmpty ? "It answered with the number \(response.statusCode)" : reason)
        }
    }

    /// The hosts explain a failure with a text, a list of texts, or a list for each field.
    static func reason(in data: Data) -> String {
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: data) else { return "" }
        func texts(_ value: JSONValue?) -> [String] {
            switch value {
            case let .text(text): [text]
            case let .list(list): list.flatMap { texts($0) }
            case let .object(object):
                object["message"].map { texts($0) }
                    ?? object.sorted { $0.key < $1.key }.flatMap { name, value in
                        texts(value).map { $0.contains(" ") ? "\(name) \($0)" : $0 }
                    }
            case .number, .flag, .nothing, nil: []
            }
        }
        guard case let .object(object) = value else { return texts(value).joined(separator: ", ") }
        // GitHub says "Validation Failed" and gives the reason in a second list.
        let reasons = texts(object["errors"])
        let all = reasons.isEmpty ? texts(object["message"] ?? object["error_description"] ?? object["error"]) : reasons
        return String(all.joined(separator: ", ").prefix(300))
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = try? Date(text, strategy: .iso8601) { return date }
            if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return date }
            if let date = try? Date(text, strategy: Date.ISO8601FormatStyle().year().month().day()) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: text))
        }
        return decoder
    }()

    // MARK: - Connection

    static let live: Transport = { request in
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw HostFailure.noConnection }
        return (data, response)
    }

    /// Keeps nothing on the disk, and never carries a token to another host.
    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpShouldSetCookies = false
        settings.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: settings, delegate: StayOnHost(), delegateQueue: nil)
    }()

    private final class StayOnHost: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _: URLSession, task: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest request: URLRequest
        ) async -> URLRequest? {
            func server(_ url: URL?) -> [String?] { [url?.scheme, url?.host(), "\(url?.port ?? 443)"] }
            return server(request.url) == server(task.originalRequest?.url) ? request : nil
        }
    }
}

/// Any JSON, for bodies with values of several kinds and for answers without a fixed form.
nonisolated enum JSONValue: Codable, Equatable, Sendable, ExpressibleByStringLiteral, ExpressibleByBooleanLiteral {
    case text(String)
    case number(Int)
    case flag(Bool)
    case list([JSONValue])
    case object([String: JSONValue])
    case nothing

    init(stringLiteral value: String) { self = .text(value) }
    init(booleanLiteral value: Bool) { self = .flag(value) }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(String.self) { self = .text(value) }
        else if let value = try? container.decode(Bool.self) { self = .flag(value) }
        else if let value = try? container.decode(Int.self) { self = .number(value) }
        else if let value = try? container.decode([JSONValue].self) { self = .list(value) }
        else if let value = try? container.decode([String: JSONValue].self) { self = .object(value) }
        else { self = .nothing }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .text(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .flag(value): try container.encode(value)
        case let .list(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        case .nothing: try container.encodeNil()
        }
    }
}
