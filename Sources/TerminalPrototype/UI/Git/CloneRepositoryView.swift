import SwiftUI

/// Finds a repository of the connected accounts, or takes any address, and gets it to this Mac.
struct CloneRepositoryView: View {
    let cloning: RepositoryClone
    /// Gets the repository, also one that was on this Mac before.
    let finish: (GitFolder) -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Clone Repository").font(.headline)
            VStack(spacing: 0) {
                search
                PanelLine()
                list.frame(height: 280)
            }
            .panelSurface()
            .disabled(cloning.isRunning)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 12) {
                FormRow(title: "Into") {
                    FolderRow(folder: cloning.parent, message: "The repository gets a folder of its own in this one.") {
                        cloning.choose(parent: $0)
                    }
                    .disabled(cloning.isRunning || opens != nil)
                } note: {
                    if let failure = cloning.failure {
                        let host = cloning.address?.host ?? "the host"
                        FormProblem(title: failure.title(host: host), advice: failure.advice(host: host))
                    } else if let problem = cloning.problem, opens == nil {
                        FormProblem(title: problem)
                    } else if let address = cloning.address, opens == nil {
                        Text(address.text).lineLimit(1).truncationMode(.middle).help(address.text)
                    } else {
                        Text(" ").accessibilityHidden(true)
                    }
                }
            }
            buttons
        }
        .padding(20)
        .frame(width: 540)
        .task { await cloning.look() }
        .onChange(of: cloning.address, initial: true) { cloning.suggestParent() }
        .onChange(of: cloning.text) { cloning.selection = cloning.found.first?.id }
    }

    // MARK: - List

    private var search: some View {
        @Bindable var cloning = cloning
        return HStack(spacing: 8) {
            SearchMark()
            CommandField(prompt: "Search your repositories, or paste an address", text: $cloning.text, onCommand: takes)
            if cloning.waiting > 0 { ProgressView().controlSize(.small) }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
    }

    @ViewBuilder private var list: some View {
        let found = cloning.found
        if let address = cloning.typedAddress {
            PanelNote(title: address.name, text: address.owner)
        } else if !found.isEmpty {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(found) { row($0) }
                        problems
                    }
                    .padding(6)
                }
                .onChange(of: cloning.selection) { _, id in if let id { proxy.scrollTo(id) } }
            }
        } else if cloning.waiting > 0 {
            Color.clear
        } else if cloning.offers.isEmpty, cloning.failures.isEmpty {
            PanelNote(
                title: "No account to search",
                text: "Connect one to see its repositories, or paste the address of any repository."
            ) {
                TextButton(title: "Accounts…") {
                    close()
                    cloning.service.onAccounts()
                }
            }
        } else if cloning.offers.isEmpty {
            VStack { problems }.padding(12).frame(maxHeight: .infinity, alignment: .top)
        } else {
            PanelNote(title: "Nothing found", text: "Paste its address if your accounts do not list it.")
        }
    }

    /// The accounts that did not answer.
    private var problems: some View {
        ForEach(cloning.service.accounts.accounts) { account in
            if let failure = cloning.failures[account.id] {
                FormProblem(
                    title: "\(account.username): \(failure.title(host: account.hostTitle))", advice: failure.advice
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
            }
        }
    }

    private func row(_ offer: RepositoryClone.Offer) -> some View {
        PanelRow(label: offer.repository.path, isSelected: offer.id == cloning.selection, height: 30, onSecondClick: go) {
            cloning.selection = offer.id
        } leading: {
            HostMark(kind: offer.account.kind).foregroundStyle(Color.brandMuted).frame(width: 18)
        } content: {
            Text(offer.repository.name).layoutPriority(1)
            Text(offer.repository.owner).foregroundStyle(Color.brandMuted).truncationMode(.head)
            Spacer(minLength: 8)
            Group {
                if offer.folder != nil { Text("On this Mac") } else if let date = offer.repository.changed {
                    Text(date.ageLabel)
                }
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(Color.brandMuted)
            .fixedSize()
        } actions: {}
            .font(.system(size: 12))
            .help(offer.repository.summary.isEmpty ? offer.repository.path : offer.repository.summary)
    }

    private func takes(_ command: Selector) -> Bool {
        let found = cloning.found
        let index = found.firstIndex { $0.id == cloning.selection }
        switch command {
        case #selector(NSResponder.moveDown) where !found.isEmpty:
            cloning.selection = found[index.map { min($0 + 1, found.count - 1) } ?? 0].id
        case #selector(NSResponder.moveUp) where !found.isEmpty:
            cloning.selection = found[index.map { max($0 - 1, 0) } ?? 0].id
        case #selector(NSResponder.insertNewline): go()
        default: return false
        }
        return true
    }

    // MARK: - Buttons

    /// The folder of a repository that is here already.
    private var opens: String? { cloning.selected?.folder }

    private var buttons: some View {
        HStack(spacing: 8) {
            if cloning.isRunning {
                ProgressView().controlSize(.small)
                Text(cloning.progress ?? "Connecting").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer()
            if cloning.isRunning {
                Button("Stop", role: .cancel) { cloning.stop() }.keyboardShortcut(.cancelAction)
            } else {
                Button("Cancel", role: .cancel, action: close).keyboardShortcut(.cancelAction)
                Button(opens == nil ? "Clone" : "Open", action: go)
                    .keyboardShortcut(.defaultAction)
                    .disabled(opens == nil && !cloning.canRun)
            }
        }
    }

    private func go() {
        if let opens, let folder = GitFolder(root: opens) {
            close()
            return finish(folder)
        }
        guard let work = cloning.run() else { return }
        Task {
            guard let repository = await work.value else { return }
            close()
            finish(repository.folder)
        }
    }
}
