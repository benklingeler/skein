import Foundation

/// Small files with what the user made in the app. Only the user can read them.
nonisolated enum SavedFile {
    /// Nil if there is no file, or if it cannot be read. Then it moves aside, because the next change must not write
    /// over what the user may still repair.
    static func read<Value: Decodable>(_ type: Value.Type, from file: URL) -> Value? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            NSLog("%@ could not be read: %@", file.lastPathComponent, "\(error)")
            try? FileManager.default.moveItem(
                at: file, to: file.deletingPathExtension().appendingPathExtension("unreadable \(UUID().uuidString).json")
            )
            return nil
        }
    }

    static func write(_ value: some Encodable, to file: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(value).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch {
            NSLog("%@ could not be saved: %@", file.lastPathComponent, error.localizedDescription)
        }
    }
}
