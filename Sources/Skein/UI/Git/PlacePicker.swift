import SwiftUI

/// Every place that a new repository can go to: the ones that its neighbors speak for, then all groups of all accounts
/// as a tree.
struct PlacePicker: View {
    let creation: RepositoryCreation
    let close: () -> Void
    @State private var text = ""
    @State private var selected = 0
    /// The group that gets a new one inside of it.
    @State private var outer: RepositoryTarget?
    @State private var newGroup = ""

    /// A place in the list, with the number of groups around it that are in the list too.
    private struct Entry: Identifiable {
        let target: RepositoryTarget
        var depth = 0
        var isSuggested = false

        var id: String { "\(isSuggested) \(target.account.id) \(target.owner)" }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                SearchMark()
                CommandField(prompt: "Search groups and accounts", text: $text, onCommand: takes)
            }
            .padding(.horizontal, 14)
            .frame(height: 38)
            PanelLine()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) { list }.padding(6)
                }
                .onChange(of: selected) { if entries.indices.contains(selected) { proxy.scrollTo(entries[selected].id) } }
            }
            .frame(height: 320)
            PanelLine()
            HStack(spacing: 6) {
                if creation.start != .repository {
                    TextButton(title: "Only on This Mac", help: "You can publish it later") { choose(.nowhere) }
                }
                Spacer()
                TextButton(title: "Accounts…", help: "Shows which accounts are connected") {
                    close()
                    creation.service.onAccounts()
                }
            }
            .padding(10)
        }
        .frame(width: 380)
        .onChange(of: text) { selected = 0 }
    }

    // MARK: - List

    @ViewBuilder private var list: some View {
        let suggested = suggestions
        if !suggested.isEmpty {
            PanelTitle("Suggested")
            ForEach(suggested) { row($0) }
        }
        ForEach(creation.service.accounts.accounts) { account in
            let places = entries(of: account)
            if !places.isEmpty || text.isEmpty {
                PanelTitle("\(account.hostTitle), \(account.username)").padding(.top, 4)
                ForEach(places) { row($0) }
                if places.isEmpty { note(for: account) }
            }
        }
        if entries.isEmpty, !text.isEmpty { PanelNote(title: "No group has this name").frame(height: 200) }
        if creation.service.accounts.accounts.isEmpty, suggested.isEmpty {
            PanelNote(title: "No account is connected", text: "Connect one to put repositories on GitHub or GitLab.")
                .frame(height: 260)
        }
    }

    @ViewBuilder private func row(_ entry: Entry) -> some View {
        let target = entry.target
        let place = target.place
        PanelRow(
            label: target.owner, isSelected: entries.indices.contains(selected) && entries[selected].id == entry.id
        ) { choose(.host(target)) } leading: {
            Group {
                if entry.isSuggested { HostMark(kind: target.account.kind) } else {
                    Image(systemName: place.isPersonal ? "person" : "folder").font(.system(size: 11))
                }
            }
            .foregroundStyle(Color.brandMuted)
            .frame(width: 16)
            .padding(.leading, CGFloat(entry.depth) * 14)
            .accessibilityHidden(true)
        } content: {
            if entry.isSuggested || !text.isEmpty {
                Text(target.owner).truncationMode(.head)
            } else {
                Text(place.name)
                if place.name.lowercased() != place.path.folderName.lowercased() {
                    Text(place.path.folderName).foregroundStyle(Color.brandMuted)
                }
            }
            if !target.missing.isEmpty { Text("new").foregroundStyle(Color.brandMuted) }
            Spacer(minLength: 0)
            if creation.target?.owner == target.owner { Image(systemName: "checkmark").font(.system(size: 11, weight: .medium)) }
        } actions: {
            if place.takesGroups, target.missing.isEmpty {
                IconButton(label: "New group in \(place.name)", symbol: "folder.badge.plus") {
                    (outer, newGroup) = (outer == target ? nil : target, "")
                }
            }
        }
        .font(.system(size: 12))
        .disabled(!place.takesRepositories && target.missing.isEmpty && !place.takesGroups)
        .opacity(place.takesRepositories || !target.missing.isEmpty ? 1 : 0.5)
        .help(place.takesRepositories ? target.owner : "This account may not create repositories in \(target.owner)")
        if outer == target, !entry.isSuggested { groupField(in: target, depth: entry.depth + 1) }
    }

    private func groupField(in target: RepositoryTarget, depth: Int) -> some View {
        HStack(spacing: 6) {
            TextField("New group", text: $newGroup, prompt: Text("Name of the new group"))
                .panelField()
                .onSubmit { addGroup(in: target) }
            TextButton(title: "Use", isMain: true) { addGroup(in: target) }
                .disabled(RepositoryPlaces.slug(newGroup).isEmpty)
        }
        .padding(.leading, 8 + CGFloat(depth) * 14)
        .padding(.trailing, 8)
        .padding(.vertical, 4)
    }

    /// The group is made together with the repository, so that closing the form leaves nothing behind.
    private func addGroup(in target: RepositoryTarget) {
        let name = RepositoryPlaces.slug(newGroup)
        guard !name.isEmpty else { return }
        choose(.host(RepositoryTarget(account: target.account, place: target.place, missing: [name])))
    }

    @ViewBuilder private func note(for account: HostAccount) -> some View {
        Group {
            if !account.hasToken {
                Text("Without a token, Skein cannot see the groups.")
            } else if case let .failure(failure) = creation.places[account.id] {
                Text([failure.title(host: account.hostTitle), failure.advice].compactMap(\.self).joined(separator: ". "))
                TextButton(title: "Try Again", size: .small) { Task { await creation.readPlaces(isFresh: true) } }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Color.brandMuted)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    // MARK: - Entries

    private var suggestions: [Entry] {
        SearchRank.sort(creation.suggestions, by: text, name: \.target.owner, note: { _ in "" })
            .map { Entry(target: $0.target, isSuggested: true) }
    }

    /// Everything that can be chosen, in the order of the list.
    private var entries: [Entry] {
        suggestions + creation.service.accounts.accounts.flatMap(entries).filter(\.target.place.takesRepositories)
    }

    private func entries(of account: HostAccount) -> [Entry] {
        guard case let .success(places) = creation.places[account.id] else { return [] }
        guard text.isEmpty else {
            return SearchRank.sort(places, by: text, name: \.path, note: \.name)
                .map { Entry(target: RepositoryTarget(account: account, place: $0)) }
        }
        let sorted = places.sorted { left, right in
            left.isPersonal != right.isPersonal ? left.isPersonal
                : left.path.lowercased().split(separator: "/").lexicographicallyPrecedes(
                    right.path.lowercased().split(separator: "/")
                )
        }
        let paths = Set(places.filter { !$0.isPersonal }.map(\.path))
        return sorted.map { place in
            var (depth, parent) = (0, place.parent)
            while !parent.isEmpty {
                if paths.contains(parent) { depth += 1 }
                parent = (parent as NSString).deletingLastPathComponent
            }
            return Entry(target: RepositoryTarget(account: account, place: place), depth: depth)
        }
    }

    // MARK: - Keys

    private func takes(_ command: Selector) -> Bool {
        let count = entries.count
        switch command {
        case #selector(NSResponder.moveDown): if count > 0 { selected = (selected + 1) % count }
        case #selector(NSResponder.moveUp): if count > 0 { selected = (selected + count - 1) % count }
        case #selector(NSResponder.insertNewline):
            if entries.indices.contains(selected) { choose(.host(entries[selected].target)) }
        case #selector(NSResponder.cancelOperation): close()
        default: return false
        }
        return true
    }

    private func choose(_ destination: RepositoryCreation.Destination) {
        if case let .host(target) = destination, !target.place.takesRepositories, target.missing.isEmpty { return }
        creation.choose(destination)
        close()
    }
}
