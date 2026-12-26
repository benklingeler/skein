import SwiftUI

/// Connects an account with a token, or changes how a connected one is used.
struct AccountEditor: View {
    enum Subject: Identifiable {
        case new
        case known(HostAccount)

        var id: String {
            switch self {
            case .new: "new"
            case let .known(account): account.id.uuidString
            }
        }
    }

    private enum Server: CaseIterable {
        case github, gitlab, own

        var title: String {
            switch self {
            case .github: "GitHub"
            case .gitlab: "GitLab"
            case .own: "Own Server"
            }
        }
    }

    let git: GitService
    let close: () -> Void
    private let known: HostAccount?
    @State private var server = Server.github
    @State private var ownHost = ""
    @State private var ownKind = HostKind.gitlab
    @State private var token = ""
    @State private var sshHost: String?
    @State private var identity: GitIdentity
    /// Whose key the host knows under the chosen name. Nil until it answered.
    @State private var keyOwner: KeyOwner?
    @State private var failure: String?
    @State private var isConnecting = false
    @State private var work: Task<Void, Never>?

    private enum KeyOwner: Equatable {
        case nobody
        case account(String)
    }

    init(subject: Subject, git: GitService, close: @escaping () -> Void) {
        self.git = git
        self.close = close
        if case let .known(account) = subject { known = account } else { known = nil }
        _sshHost = State(initialValue: known?.sshHost)
        _identity = State(initialValue: known?.identity ?? GitIdentity(name: "", email: ""))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(known.map { "\($0.username) on \($0.hostTitle)" } ?? "Add Account").font(.headline)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 14) {
                if known == nil { serverRows }
                tokenRow
                keyRow
                senderRow
            }
            .disabled(isConnecting)
            HStack(spacing: 8) {
                Spacer()
                if isConnecting { ProgressView().controlSize(.small) }
                Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                Button(known == nil ? "Connect" : "Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isConnecting || !canSave)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(20)
        .frame(width: 480)
        .task(id: sshHost) { await askForKeyOwner() }
        .onChange(of: host) { (sshHost, failure) = (nil, nil) }
    }

    // MARK: - Server

    private var kind: HostKind { known?.kind ?? (server == .github ? .github : server == .gitlab ? .gitlab : ownKind) }

    /// Without what people copy along with the address.
    private var host: String {
        if let known { return known.host }
        switch server {
        case .github: return "github.com"
        case .gitlab: return "gitlab.com"
        case .own:
            let text = ownHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return String(text.replacing(#/^[a-z]+:\/\//#, with: "").prefix { $0 != "/" })
        }
    }

    @ViewBuilder private var serverRows: some View {
        FormRow(title: "Server") {
            Picker("Server", selection: $server) {
                ForEach(Server.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
        if server == .own {
            FormRow(title: "Address") {
                HStack(spacing: 8) {
                    TextField("Address", text: $ownHost, prompt: Text("git.example.com")).labelsHidden()
                    Picker("Runs", selection: $ownKind) {
                        Text("GitLab").tag(HostKind.gitlab)
                        Text("GitHub Enterprise").tag(HostKind.github)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
        }
    }

    // MARK: - Token

    private var tokenRow: some View {
        FormRow(title: "Token") {
            HStack(spacing: 8) {
                SecureField("Token", text: $token, prompt: Text(tokenPrompt)).labelsHidden()
                Button("Create One…") {
                    if let page = HostAccount.tokenPage(kind: kind, host: host) { git.openPage(page) }
                }
                .disabled(host.isEmpty)
                .help("Opens the page of \(host.isEmpty ? "the server" : host) that makes one, filled in")
            }
        } note: {
            if let failure {
                FormProblem(title: failure)
            } else {
                Text("It needs \(kind == .gitlab ? "the right “api”" : "the rights “repo”, “read:org” and “workflow”"). "
                    + "Skein keeps it in the keychain of this Mac.")
            }
        }
    }

    private var tokenPrompt: String {
        switch known?.keeper {
        case nil: "Paste it here"
        case .keychain?: "Stays the same"
        case .gh?: "Comes from gh"
        case .glab?: "Comes from glab"
        case HostAccount.TokenKeeper.none?: "None, git signs in with the SSH key"
        }
    }

    // MARK: - Key

    /// The names for the host in the settings of ssh, then the host itself.
    private var sshHosts: [String] {
        let name = String(host.prefix { $0 != ":" })
        let names = name.isEmpty ? [] : git.ssh.names(of: name)
        return (names + (names.contains(name) || name.isEmpty ? [] : [name])
            + [known?.sshHost].compactMap(\.self).filter { !names.contains($0) && $0 != name })
    }

    private var keyRow: some View {
        FormRow(title: "Git signs in") {
            Picker("Git signs in", selection: $sshHost) {
                if known?.keeper != HostAccount.TokenKeeper.none || !token.isEmpty {
                    Text("With the token").tag(String?.none)
                }
                ForEach(sshHosts, id: \.self) { name in
                    Text(name == host ? "With an SSH key" : "With the SSH key of \(name)").tag(String?.some(name))
                }
            }
            .labelsHidden()
            .fixedSize()
        } note: {
            switch keyOwner {
            case let .account(name)? where known != nil && name.lowercased() != known?.username.lowercased():
                FormProblem(title: "This key belongs to \(name)")
            case let .account(name)?: Text("The key belongs to \(name).")
            case .nobody?:
                FormProblem(title: "\(host) does not know the key", advice: "Add it to the account there, or choose another way.")
            case nil: EmptyView()
            }
        }
    }

    private func askForKeyOwner() async {
        keyOwner = nil
        guard let sshHost else { return }
        let account = await git.tools.account(host: host, kind: kind, sshHost: sshHost)
        if !Task.isCancelled { keyOwner = account.map { .account($0.username) } ?? .nobody }
    }

    // MARK: - Sender

    private var senderRow: some View {
        FormRow(title: "Commits from") {
            TextField("Name", text: $identity.name, prompt: Text("Name")).labelsHidden()
            TextField("Email", text: $identity.email, prompt: Text("Email address")).labelsHidden()
        } note: {
            Text("For new repositories of this account. Leave it empty to use the settings of git.")
        }
    }

    private var sender: GitIdentity? {
        let new = GitIdentity(
            name: identity.name.trimmingCharacters(in: .whitespaces), email: identity.email.trimmingCharacters(in: .whitespaces)
        )
        return new.isComplete ? new : nil
    }

    // MARK: - Saving

    /// Half an identity is a slip, not a wish.
    private var canSave: Bool {
        let hasToken = !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return !host.isEmpty && (known != nil || hasToken) && identity.name.isEmpty == identity.email.isEmpty
    }

    private func save() {
        var account = known ?? HostAccount(kind: kind, host: host, username: "", keeper: .keychain)
        (account.sshHost, account.identity) = (sshHost, sender)
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            git.accounts.update(account)
            return close()
        }
        (isConnecting, failure) = (true, nil)
        work = Task {
            do {
                try await git.accounts.connect(account, token: token)
                close()
            } catch is CancellationError {
                return
            } catch let error as AccountStore.WrongAccount {
                failure = "This token belongs to \(error.username)"
            } catch HostFailure.signedOut {
                failure = "\(host) does not accept this token"
            } catch let error as HostFailure {
                failure = error.title(host: host)
            } catch {
                failure = error.localizedDescription
            }
            isConnecting = false
        }
    }

    private func cancel() {
        work?.cancel()
        close()
    }
}
