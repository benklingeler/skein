import SwiftUI

/// Asks to merge the branch: a pull request on GitHub, a merge request on GitLab.
struct RequestForm: View {
    let model: GitPanelModel
    @State private var targets: [String] = []
    /// The repository that this one is a copy of. The host decides there what may be merged.
    @State private var original: String?

    private var repository: GitRepository { model.repository }
    private var kind: HostKind { repository.pages?.kind ?? .other }
    private var goesOnInBrowser: Bool { !repository.canCreateRequest || original != nil }

    var body: some View {
        Group {
            if let request = repository.newRequest {
                // The draft goes away once the host took it, while the fields are still on the screen.
                form(Binding { repository.newRequest ?? request } set: { new in
                    if repository.newRequest != nil { repository.newRequest = new }
                })
                PanelLine()
                buttons(request)
            } else {
                Spacer()
            }
        }
        .task(id: repository.state.headName) {
            if repository.newRequest?.branch != repository.state.headName {
                repository.newRequest = await repository.requestDraft()
            }
            targets = await repository.targets()
            original = await repository.original()
        }
    }

    private func form(_ draft: Binding<RequestDraft>) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if goesOnInBrowser { browserNote }
                field("Merge into") {
                    MenuButton(menu: { menu(draft) }) { open in
                        Button(action: open) {
                            HStack(spacing: 6) {
                                Text(draft.wrappedValue.target).truncationMode(.middle)
                                Spacer(minLength: 6)
                                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .medium))
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .focusable(false)
                        .panelField()
                    }
                }
                if !goesOnInBrowser {
                    field("Title") {
                        TextField("Title", text: draft.title, prompt: Text("What the branch does")).panelField()
                    }
                    field("Description") {
                        MessageField(
                            prompt: "Why, and what to look at", text: draft.text, minimumHeight: 110, maximumHeight: 260
                        )
                    }
                    Toggle("Draft, not ready to merge yet", isOn: draft.isDraft).toggleStyle(.checkbox)
                }
            }
            .font(.system(size: 12))
            .lineLimit(1)
            .padding(12)
        }
    }

    private var browserNote: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(original.map { "This repository is a copy of \($0). \(repository.hostName) asks there where it goes." }
                ?? "Skein has no account on \(repository.hostName) yet, so this goes on in the browser.")
                .foregroundStyle(Color.brandMuted)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
            if original == nil {
                TextButton(title: "Add Account…", size: .small, action: repository.service.onAccounts)
            }
        }
    }

    private func field(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).foregroundStyle(Color.brandMuted)
            content()
        }
    }

    private func menu(_ draft: Binding<RequestDraft>) -> NSMenu {
        NSMenu([(targets.isEmpty ? [draft.wrappedValue.target] : targets).map { name in
            MenuAction(name) { draft.wrappedValue.target = name }
        }])
    }

    // MARK: - Buttons

    private func buttons(_ draft: RequestDraft) -> some View {
        HStack(spacing: 6) {
            Text(hint).font(.system(size: 11)).foregroundStyle(Color.brandMuted).lineLimit(2)
            Spacer(minLength: 6)
            TextButton(title: "Open in Browser", isMain: goesOnInBrowser) { openInBrowser(draft) }
            if !goesOnInBrowser {
                TextButton(title: "Create", help: "Command and Return", isMain: true) { create(draft) }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty || repository.isBusy)
            }
        }
        .padding(12)
    }

    /// What the request does not have yet.
    private var hint: String {
        let (changes, ahead) = (repository.status.changes.count, repository.status.ahead)
        if changes > 0 { return "\(GitRepository.count(changes, "change")) not committed" }
        return ahead > 0 && !goesOnInBrowser ? "Pushes \(GitRepository.count(ahead, "commit")) first" : ""
    }

    private func create(_ draft: RequestDraft) {
        Task {
            if await repository.createRequest(draft).value { model.page = .changes }
        }
    }

    private func openInBrowser(_ draft: RequestDraft) {
        let page = repository.pages?.newRequest(from: repository.state.remoteBranch ?? draft.branch, into: draft.target)
        if let page { repository.service.openPage(page) }
    }
}
