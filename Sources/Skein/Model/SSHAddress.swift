import Foundation

/// The computer in a link such as ssh://user@example.com:2222. Links come from web pages, so nothing but names and
/// a number gets into the command.
struct SSHAddress: Equatable {
    let user: String?
    let host: String
    let port: Int?

    init?(_ link: URL) {
        guard link.scheme?.lowercased() == "ssh", let host = link.host(percentEncoded: false), Self.isName(host) else {
            return nil
        }
        let user = link.user(percentEncoded: false)
        if let user, !Self.isName(user) { return nil }
        self.user = user
        self.host = host
        port = link.port
    }

    var command: String {
        ["ssh", port.map { "-p \($0)" }, (user.map { $0 + "@" } ?? "") + host].compactMap(\.self).joined(separator: " ")
    }

    /// One that starts with a dash would be an option for ssh.
    private static func isName(_ text: String) -> Bool {
        text.wholeMatch(of: /[A-Za-z0-9_:][A-Za-z0-9_.:\-]*/) != nil
    }
}
