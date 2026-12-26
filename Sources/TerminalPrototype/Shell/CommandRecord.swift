import Foundation

/// A command that ran in one of the terminals.
nonisolated struct CommandRecord: Codable, Equatable, Sendable {
    var command: String
    var directory: String?
    var date: Date
    var exitCode: Int?
    var seconds: Double?
}

nonisolated extension CommandRecord {
    var hasFailed: Bool { (exitCode ?? 0) != 0 }

    /// How long it ran, such as "3.2 sec". Nil below a second, which nobody waits for.
    var time: String? {
        guard let seconds, seconds >= 1 else { return nil }
        return Duration.seconds(seconds).formatted(
            .units(
                allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2,
                fractionalPart: seconds < 10 ? .init(lengthLimits: 0 ... 1) : .hide
            )
            .locale(Locale(identifier: "en_US"))
        )
    }

    /// Such as "Failed with exit code 2 after 20 sec".
    var result: String {
        let end = hasFailed ? "Failed with exit code \(exitCode ?? 1)" : "Finished"
        return time.map { "\(end) after \($0)" } ?? end
    }

    /// The same where there is little room, such as "Exit 2, 20 sec". Nil if there is nothing to tell.
    var shortResult: String? {
        let parts = [hasFailed ? "Exit \(exitCode ?? 1)" : nil, time].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
