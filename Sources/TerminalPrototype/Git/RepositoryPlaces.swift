import Foundation

/// Where a new repository belongs, learned from the ones that are already on this Mac. Many people keep the groups of
/// their host as folders: what lies in ~/Code/clients/acme is in the group "agency/clients/acme". Then a folder
/// that has no repository yet still says where it goes.
nonisolated struct RepositoryPlaces: Sendable {
    /// A folder and the group on a host that belong together.
    private struct Pair: Hashable {
        let folder: String
        let access: RemoteAddress.Access
        /// As in the address, so it can be a name from ~/.ssh/config, or have a port.
        let host: String
        /// Without the ones above it that have the same names as the folders. Empty at the top of the host.
        let owner: String
    }

    struct Guess: Equatable, Sendable {
        let access: RemoteAddress.Access
        let host: String
        /// Such as "agency/clients/acme".
        let owner: String
        /// How many repositories say so.
        let count: Int
        /// The folder that these repositories are in, directly or deeper.
        let folder: String
        /// Whether they are right beside the new one.
        let isExact: Bool
        /// Who most of them have their commits from. Nil if they leave it to git.
        let identity: GitIdentity?
    }

    private var pairs: [Pair: [LocalRepository]] = [:]

    init(_ repositories: [LocalRepository]) {
        for repository in repositories {
            guard let remote = repository.remote, remote.access != .file else { continue }
            var folder = Self.parts(repository.id).dropLast()
            var owner = Self.parts(remote.owner)[...]
            // Each step up holds as long as the folder and the group have the same name.
            while true {
                let pair = Pair(
                    folder: "/" + folder.joined(separator: "/"), access: remote.access, host: remote.server,
                    owner: owner.joined(separator: "/")
                )
                pairs[pair, default: []].append(repository)
                guard let name = folder.last, let group = owner.last, Self.slug(name) == Self.slug(group) else { break }
                folder.removeLast()
                owner.removeLast()
            }
        }
    }

    /// The groups that a repository in this folder could belong to, the most likely one first. The group itself may
    /// not exist yet.
    func owners(in folder: String) -> [Guess] {
        let names = Self.parts(folder)
        return stride(from: names.count, to: 0, by: -1).flatMap { depth -> [Guess] in
            let around = "/" + names.prefix(depth).joined(separator: "/")
            let inside = names.dropFirst(depth).map(Self.slug)
            return pairs.filter { $0.key.folder == around && !$0.key.owner.isEmpty }.map { pair, repositories in
                Guess(
                    access: pair.access, host: pair.host,
                    owner: ([pair.owner] + inside).joined(separator: "/"), count: repositories.count, folder: around,
                    isExact: inside.isEmpty, identity: Self.identity(of: repositories)
                )
            }
            .sorted { ($0.count, $1.owner) > ($1.count, $0.owner) }
        }
    }

    /// The folders that a repository of a host could go into, the most likely one first. They may not exist yet.
    func folders(for address: RemoteAddress) -> [String] {
        let owner = Self.parts(address.owner)
        return stride(from: owner.count, through: 0, by: -1).flatMap { depth -> [String] in
            let around = owner.prefix(depth).joined(separator: "/")
            return pairs.filter { $0.key.owner == around && $0.key.host == address.server }
                .sorted { ($0.value.count, $1.key.folder) > ($1.value.count, $0.key.folder) }
                .map { ([$0.key.folder] + owner.dropFirst(depth)).joined(separator: "/") }
        }
    }

    private static func parts(_ path: String) -> [String] { path.split(separator: "/").map(String.init) }

    /// If as many leave it to git as have one of their own, the one of their own counts. Between two of those, the order
    /// of their addresses decides, so that the answer is always the same.
    private static func identity(of repositories: [LocalRepository]) -> GitIdentity? {
        let counts = Dictionary(grouping: repositories, by: \.identity).mapValues(\.count)
        return counts.max { left, right in
            (left.value, left.key?.email ?? "", left.key?.name ?? "")
                < (right.value, right.key?.email ?? "", right.key?.name ?? "")
        }?.key ?? nil
    }

    /// A name in the form that hosts take in an address, such as "Acme-Shop" for "Acme Shop".
    static func addressName(_ name: String) -> String {
        name.replacing("ß", with: "ss").folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US"))
            .replacing(/[^A-Za-z0-9._-]+/, with: "-").replacing(/-{2,}/, with: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: "-."))
    }

    /// The same without capital letters, as groups have it.
    static func slug(_ name: String) -> String { addressName(name).lowercased() }
}
