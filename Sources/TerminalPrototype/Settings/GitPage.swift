import SwiftUI

/// The accounts on GitHub and GitLab, and how Skein works with repositories.
struct GitPage: View {
    @Bindable var settings: AppSettings
    let git: GitService
    @State private var edited: AccountEditor.Subject?
    @State private var removed: HostAccount?
    /// Accounts from this Mac that are being connected, and why others could not be.
    @State private var connecting: Set<HostAccount.ID> = []
    @State private var failures: [HostAccount.ID: HostFailure] = [:]

    private var accounts: AccountStore { git.accounts }

    var body: some View {
        Form {
            Section("Accounts") {
                ForEach(accounts.accounts) { row($0) }
                if accounts.accounts.isEmpty {
                    Text("Connect an account to create repositories on GitHub or GitLab, to see requests and checks, "
                        + "and to sign in without a password.")
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Button("Add Account…") { edited = .new }
                    Button("Find on This Mac", action: search).disabled(accounts.isSearching)
                    if accounts.isSearching { ProgressView().controlSize(.small) }
                }
            }
            if let found = accounts.found, !accounts.isSearching { foundAccounts(found) }
            Section("Repositories") {
                Picker("Look for new commits", selection: $settings.fetchPause) {
                    ForEach(AppSettings.FetchPause.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker(selection: $settings.pullStyle) {
                    Text("Put mine on top").tag(AppSettings.PullStyle.rebase)
                    Text("Merge both").tag(AppSettings.PullStyle.merge)
                } label: {
                    Explained("If both sides have new commits", "On top keeps the history in one line, which git calls a "
                        + "rebase. A repository where git has a setting of its own for this keeps that one.")
                }
                Toggle("Show the status bar", isOn: $settings.showsStatusBar)
            }
            projects
        }
        .formStyle(.grouped)
        .task {
            // Asking for keys can bring up the window of a password manager, so it only happens by itself once.
            if accounts.accounts.isEmpty, accounts.found == nil { search() }
            await accounts.check()
        }
        .sheet(item: $edited) { subject in
            AccountEditor(subject: subject, git: git) { edited = nil }
        }
        .confirmationDialog(
            "Disconnect \(removed?.username ?? "") on \(removed?.hostTitle ?? "")?",
            isPresented: Binding(get: { removed != nil }, set: { if !$0 { removed = nil } }), presenting: removed
        ) { account in
            Button("Disconnect", role: .destructive) { accounts.remove(account) }
        } message: { account in
            Text(account.keeper == .keychain
                ? "Skein deletes the token from the keychain. Your repositories stay as they are."
                : "Your repositories stay as they are.")
        }
    }

    // MARK: - Accounts

    private func row(_ account: HostAccount) -> some View {
        let problem = AccountProblem(account, in: accounts)
        return LabeledContent {
            HStack(spacing: 2) {
                if problem?.canSignIn == true { Button("Sign In…") { edited = .known(account) }.padding(.trailing, 4) }
                IconButton(label: "Edit \(account.username)", symbol: "pencil") { edited = .known(account) }
                IconButton(label: "Disconnect \(account.username)", symbol: "minus.circle") { removed = account }
            }
        } label: {
            name(of: account)
            Text(account.wayIn)
            if let problem { Text(problem.text).foregroundStyle(Color.brandCoral) }
        }
    }

    private func name(of account: HostAccount) -> some View {
        HStack(spacing: 6) {
            HostMark(kind: account.kind)
            Text(account.username).lineLimit(1).truncationMode(.middle)
        }
    }

    private func foundAccounts(_ found: [HostAccount]) -> some View {
        Section("Found on this Mac") {
            ForEach(found) { account in
                LabeledContent {
                    if connecting.contains(account.id) { ProgressView().controlSize(.small) } else {
                        Button("Add") { connect([account]) }.accessibilityLabel("Add \(account.username)")
                    }
                } label: {
                    name(of: account)
                    Text(account.wayIn)
                    if let failure = failures[account.id] {
                        Text(failure.title(host: account.hostTitle)).foregroundStyle(Color.brandCoral)
                    }
                }
            }
            if found.isEmpty {
                Text(accounts.accounts.isEmpty
                    ? "None. Skein looks for sign-ins of gh and glab, and for SSH keys that a host knows."
                    : "No other account")
                    .foregroundStyle(.secondary)
            } else if found.count > 1 {
                Button("Add All") { connect(found) }.disabled(!connecting.isEmpty)
            }
        }
    }

    private func search() {
        failures = [:]
        Task { await accounts.search(ssh: git.ssh) }
    }

    private func connect(_ found: [HostAccount]) {
        for account in found {
            connecting.insert(account.id)
            failures[account.id] = nil
            Task {
                do { try await accounts.connect(account) } catch { failures[account.id] = error as? HostFailure ?? .noConnection }
                connecting.remove(account.id)
            }
        }
    }

    // MARK: - Projects

    private var projects: some View {
        Section("Folders with projects") {
            ForEach(settings.projectFolders, id: \.self) { folder in
                LabeledContent(folder.abbreviatingHome) {
                    IconButton(label: "Leave out \(folder.folderName)", symbol: "minus.circle") {
                        settings.projectFolders.removeAll { $0 == folder }
                    }
                }
            }
            if settings.projectFolders.isEmpty {
                let usual = LocalRepository.usualFolders().map(\.abbreviatingHome)
                Text(usual.isEmpty
                    ? "Skein finds your repositories in the folders that you add."
                    : "Skein finds your repositories in \(usual.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))), "
                    + "until you add a folder.")
                    .foregroundStyle(.secondary)
            }
            Button("Add Folder…", action: addFolder)
        }
        .onChange(of: settings.projectFolders) { Task { await git.list.update() } }
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.message = "Skein lists every repository in these folders."
        panel.prompt = "Add"
        if panel.runModal() == .OK { settings.addProjectFolders(panel.urls.map(\.path)) }
    }
}

extension AppSettings.FetchPause {
    var title: String {
        switch self {
        case .short: "Every 5 minutes"
        case .normal: "Every 15 minutes"
        case .long: "Every hour"
        case .never: "Only when I ask"
        }
    }
}
