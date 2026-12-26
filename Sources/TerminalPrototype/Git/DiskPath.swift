import Foundation

nonisolated extension String {
    /// The same path as the disk has it: without links and dots, and with the capital letters of the folders. A shell
    /// says "~/code" after "cd ~/code", while git and the watcher of the folder say "~/Code". What does not exist yet
    /// keeps its name.
    var onDisk: String {
        var known = self as NSString
        var missing: [String] = []
        while known.length > 0 {
            if let path = realpath(known as String, nil) {
                defer { free(path) }
                return missing.reversed().reduce(String(cString: path)) { ($0 as NSString).appendingPathComponent($1) }
            }
            missing.append(known.lastPathComponent)
            known = known.deletingLastPathComponent as NSString
        }
        return self
    }
}
