import Foundation

/// The shells that a terminal can start.
nonisolated enum UserShell {
    /// The one that the user has chosen for this Mac.
    static var login: String {
        guard let user = getpwuid(getuid()), let shell = user.pointee.pw_shell else { return "/bin/zsh" }
        return String(cString: shell)
    }

    static func name(of path: String) -> String { URL(filePath: path).lastPathComponent }

    /// Those that Skein knows, first the ones that the user has installed.
    static func installed(
        in folders: [String] = ["/opt/homebrew/bin", "/usr/local/bin", "/run/current-system/sw/bin", "/bin"]
    ) -> [String] {
        ["zsh", "bash", "fish"].flatMap { name in folders.map { "\($0)/\(name)" } }.filter(isThere)
    }

    static func isThere(_ path: String) -> Bool { FileManager.default.isExecutableFile(atPath: path) }
}
