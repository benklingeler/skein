import Foundation

/// What to open in the app.
public struct OpenRequest: Codable, Equatable, Sendable {
    /// An absolute path of an existing folder or file.
    public var path: String
    public var line: Int?
    public var inNewWorkspace: Bool
    public var workspaceName: String?

    public init(path: String, line: Int? = nil, inNewWorkspace: Bool = false, workspaceName: String? = nil) {
        self.path = path
        self.line = line
        self.inNewWorkspace = inNewWorkspace
        self.workspaceName = workspaceName
    }

    public var isFolder: Bool { Self.isFolder(path) == true }

    static func isFolder(_ path: String) -> Bool? {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) ? isDirectory.boolValue : nil
    }
}

/// Where the running app listens. The app writes this file when it is ready and removes it when it quits.
/// Only the user can read it, because the token lets a program open tabs.
public struct Connection: Codable, Sendable {
    public static let bundleIdentifier = "dev.local.terminal-prototype"
    public static let tokenHeader = "x-terminal-token"
    public static let path = "/open"

    let port: UInt16
    let token: String

    public init(port: UInt16, token: String) {
        self.port = port
        self.token = token
    }

    public static var folder: URL { .applicationSupportDirectory.appending(path: bundleIdentifier) }

    public static func file(in folder: URL) -> URL { folder.appending(path: "connection.json") }

    public func write(to folder: URL) throws {
        let file = Self.file(in: folder).path(percentEncoded: false)
        try? FileManager.default.removeItem(atPath: file)
        let isWritten = FileManager.default.createFile(
            atPath: file, contents: try JSONEncoder().encode(self), attributes: [.posixPermissions: 0o600]
        )
        if !isWritten { throw CocoaError(.fileWriteUnknown) }
    }

    public static func remove(from folder: URL) {
        try? FileManager.default.removeItem(at: file(in: folder))
    }

    static func current(in folder: URL) -> Connection? {
        (try? Data(contentsOf: file(in: folder))).flatMap { try? JSONDecoder().decode(Connection.self, from: $0) }
    }

    func send(_ request: OpenRequest) async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(Self.path)"),
              let body = try? JSONEncoder().encode(request)
        else { return false }
        var post = URLRequest(url: url, timeoutInterval: 2)
        post.httpMethod = "POST"
        post.httpBody = body
        post.setValue(token, forHTTPHeaderField: Self.tokenHeader)
        let response = try? await URLSession(configuration: .ephemeral).data(for: post).1
        return (response as? HTTPURLResponse)?.statusCode == 204
    }
}
