import SwiftUI

/// The message for the next commit, who it is from, and the buttons that make it. Its icons stand below the checkboxes
/// of the list, and the words beside them below the names of the files.
struct CommitForm: View {
    /// The width that puts an icon at the edge of the form below the checkboxes. The history button is as wide.
    private static let iconWidth = TextButton.Size.regular.height

    let model: GitPanelModel
    let ask: (Question) -> Void
    @State private var asksForIdentity = false

    private var repository: GitRepository { model.repository }
    private var identity: GitIdentity { repository.state.config.identity }

    var body: some View {
        @Bindable var repository = model.repository
        VStack(alignment: .leading, spacing: 8) {
            if let secret = secrets.first {
                HStack(spacing: 4) {
                    Alarm().frame(width: Self.iconWidth)
                    Text(secrets.count == 1
                        ? "\(secret.name) can hold passwords or keys" : "\(secrets.count) files can hold passwords or keys")
                        .truncationMode(.middle)
                    Spacer(minLength: 6)
                    TextButton(title: "Ignore", help: "Git leaves it alone from now on", size: .small) {
                        repository.ignore(secrets)
                    }
                }
                .font(.system(size: 12))
            }
            MessageField(prompt: "What did you change?", text: $repository.draft, takesKeyboard: true)
            if identity.isComplete {
                sender
                buttons
            } else {
                IdentityForm(identity: identity, isFirst: true) { repository.setIdentity($0, everywhere: $1) }
            }
        }
        .lineLimit(1)
        .padding(12)
        .fades(with: secrets.map(\.id))
    }

    /// New files that hardly anyone wants to give away.
    private var secrets: [GitChange] {
        model.chosen.filter { $0.isNew && GitIgnore.mayHoldSecrets($0.path) }
    }

    // MARK: - Sender

    private var sender: some View {
        HStack(spacing: 6) {
            BarButton(help: "The commit is from \(identity.name), \(identity.email). Click to change it.") {
                asksForIdentity = true
            } label: {
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 13))
                    .frame(width: Self.iconWidth - 2 * BarButton<Text>.padding)
                Text(identity.email).truncationMode(.middle).padding(.leading, 5)
            }
            .popover(isPresented: $asksForIdentity, arrowEdge: .top) {
                IdentityForm(identity: identity) {
                    repository.setIdentity($0, everywhere: $1)
                    asksForIdentity = false
                }
                .padding(16)
                .frame(width: 320)
            }
            Spacer(minLength: 0)
            if let other = repository.account?.identity, other.isComplete, other.email != identity.email {
                TextButton(
                    title: "Use \(other.email)", help: "Your account on \(repository.hostName) commits with this address.",
                    size: .small
                ) { repository.setIdentity(other) }
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Color.brandMuted)
    }

    // MARK: - Buttons

    private var buttons: some View {
        HStack(spacing: 6) {
            MenuButton(menu: menu) {
                IconButton(label: "Last commit", symbol: "clock.arrow.circlepath", side: Self.iconWidth, action: $0)
            }
            .disabled(!repository.state.canChangeLastCommit || repository.isBusy)
            Spacer(minLength: 0)
            Group {
                if let word = syncWord {
                    TextButton(title: "Commit and \(word)", help: "Shift, Command and Return") { model.commit(andSync: true) }
                        .keyboardShortcut(.return, modifiers: [.command, .shift])
                }
                TextButton(title: commitTitle, help: "Command and Return", isMain: true) { model.commit(andSync: false) }
                    .keyboardShortcut(.return, modifiers: .command)
            }
            .disabled(!model.canCommit)
        }
    }

    private var commitTitle: String {
        let (chosen, all) = (model.chosen.count, model.choices.count)
        return chosen == 0 || chosen == all ? "Commit" : "Commit \(chosen) of \(all)"
    }

    /// What follows the commit. Nil where nothing can.
    private var syncWord: String? {
        switch repository.state.step {
        case .create, .finish, .none: nil
        case .publish: "Publish"
        case .pull, .sync: "Sync"
        case .push, .fetch: repository.status.branch == nil ? nil : "Push"
        }
    }

    private func menu() -> NSMenu {
        let files = model.chosen
        return NSMenu([[
            MenuAction(model.message.isEmpty ? "Add to Last Commit" : "Add to Last Commit with This Message") {
                repository.amend(model.message, files: files)
            },
            MenuAction("Undo Last Commit") { repository.undoCommit() },
        ]])
    }
}

/// Who the commits are from.
struct IdentityForm: View {
    @State var identity: GitIdentity
    /// Whether git knows nobody yet.
    var isFirst = false
    var offersEverywhere = true
    /// Gets whether it counts in all repositories.
    let save: (GitIdentity, Bool) -> Void
    @State private var isEverywhere = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(isFirst ? "Who are the commits from?" : "Commits are from").font(.system(size: 12, weight: .medium))
            TextField("Name", text: $identity.name, prompt: Text("Ada Example")).panelField()
            TextField("Email", text: $identity.email, prompt: Text(verbatim: "ada@example.com")).panelField()
            HStack {
                if offersEverywhere {
                    Toggle("In all repositories", isOn: $isEverywhere)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))
                }
                Spacer()
                TextButton(title: "Save", isMain: true) { save(trimmed, isEverywhere) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!trimmed.isComplete)
            }
        }
        .onAppear { isEverywhere = isFirst }
    }

    private var trimmed: GitIdentity {
        GitIdentity(
            name: identity.name.trimmingCharacters(in: .whitespaces), email: identity.email.trimmingCharacters(in: .whitespaces)
        )
    }
}
