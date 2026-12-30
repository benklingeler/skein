import SwiftUI

/// The form for a new repository, or for one that goes from this Mac to a host.
struct CreateRepositoryView: View {
    let creation: RepositoryCreation
    /// Gets the repository once everything is done.
    let finish: (GitRepository) -> Void
    let close: () -> Void
    @State private var choosesPlace = false
    @State private var asksForIdentity = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.headline)
            if creation.steps.isEmpty { form } else { CreationSteps(creation: creation) }
            buttons
        }
        .textFieldStyle(.roundedBorder)
        .padding(20)
        .frame(width: 500)
        .task(id: creation.subject) { if creation.subject != nil { await creation.look() } }
        .task(id: creation.question) { if !creation.isRunning { await creation.checkName() } }
        .onChange(of: creation.isRunning) {
            guard creation.isDone, !creation.isRunning, let repository = creation.repository else { return }
            close()
            finish(repository)
        }
    }

    private var title: String {
        creation.isNew ? "New Repository" : "Publish “\(creation.folder.folderName)”"
    }

    // MARK: - Form

    @ViewBuilder private var form: some View {
        @Bindable var creation = creation
        if creation.canChooseFolder {
            Picker("Start with", selection: Binding(
                get: { creation.start == .nothing ? .nothing : .folder }, set: { creation.begin($0, in: folder(for: $0)) }
            )) {
                Text("New Folder").tag(RepositoryCreation.Start.nothing)
                Text("Existing Folder").tag(RepositoryCreation.Start.folder)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 14) {
            if creation.canChooseFolder, creation.start != .nothing { folderRow("Folder") }
            FormRow(title: "Name") {
                TextField("Name", text: $creation.name, prompt: Text("my-project")).labelsHidden()
            } note: {
                nameNote
            }
            if creation.start == .nothing { folderRow("In") }
            FormRow(title: "Goes to") { placeButton } note: { placeNote }
            if let target = creation.target {
                visibility(at: target)
                if !target.isMadeByPush, creation.existing == nil {
                    FormRow(title: "Description") {
                        TextField("Description", text: $creation.summary, prompt: Text("Optional")).labelsHidden()
                    }
                }
            }
            if creation.needsCommit { sender }
            firstCommit
        }
    }

    /// The folder that a choice begins with: the one around, or the one that was open.
    private func folder(for start: RepositoryCreation.Start) -> String {
        start == .nothing ? (creation.folder as NSString).deletingLastPathComponent : creation.folder
    }

    private func folderRow(_ title: String) -> some View {
        FormRow(title: title) {
            FolderRow(
                folder: creation.folder,
                message: creation.start == .nothing
                    ? "The new folder is made in this one." : "This folder becomes a repository."
            ) { creation.take($0) }
        } note: {
            if let problem = creation.folderProblem {
                FormProblem(title: problem)
            } else if let outer = creation.outer {
                FormProblem(
                    title: "It is inside the repository “\(outer)”", advice: "A repository in another one is easily lost."
                )
            }
        }
    }

    @ViewBuilder private var nameNote: some View {
        if let problem = creation.nameProblem {
            FormProblem(title: problem)
        } else if let page = creation.page {
            HStack(spacing: 5) {
                if creation.availability == .checking { ProgressView().controlSize(.mini) }
                if creation.availability == .free { Image(systemName: "checkmark").accessibilityLabel("Free") }
                Text(page.start.absoluteString.replacing(#/^https:\/\//#, with: ""))
                    .lineLimit(1)
                    .truncationMode(.head)
                    .help(page.start.absoluteString)
            }
            if creation.availability == .unused { Text("It is there already and empty, so your commits go into it.") }
        }
        if !creation.canChooseFolder, let problem = creation.folderProblem { FormProblem(title: problem) }
    }

    // MARK: - Place

    private var placeButton: some View {
        Button { choosesPlace = true } label: {
            HStack(spacing: 6) {
                if let target = creation.target {
                    HostMark(kind: target.account.kind)
                    Text(target.owner).truncationMode(.head)
                } else if creation.destination == .nowhere {
                    HostMark(kind: nil)
                    Text("Only on this Mac")
                } else if creation.isLooking {
                    ProgressView().controlSize(.mini)
                    Text("Looking for the right place")
                } else {
                    Text("Choose a place…")
                }
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            // The one of the text, the arrow stands higher.
            .alignmentGuide(.firstTextBaseline) { $0[.lastTextBaseline] }
        }
        .popover(isPresented: $choosesPlace, arrowEdge: .bottom) {
            PlacePicker(creation: creation) { choosesPlace = false }
        }
    }

    @ViewBuilder private var placeNote: some View {
        if let target = creation.target {
            let isSuggested = creation.suggestions.first { $0.target.owner == target.owner }
            if !target.missing.isEmpty {
                let names = target.missing.map { "“\($0)”" }.joined(separator: " and ")
                Text("\(target.missing.count == 1 ? "The group" : "The groups") \(names) will be created too, with the same visibility.")
            } else if let guess = isSuggested?.guess {
                Text(reason(for: guess))
            }
            if target.isMadeByPush {
                Text("\(target.account.hostTitle) creates it with the first push, because no account with a token is connected.")
            }
        } else if !creation.isLooking, creation.service.accounts.accounts.isEmpty {
            HStack(spacing: 6) {
                Text("Connect an account to put it on GitHub or GitLab.")
                Button("Accounts…") { creation.service.onAccounts() }.controlSize(.small)
            }
        }
    }

    private func reason(for guess: RepositoryPlaces.Guess) -> String {
        let count = GitRepository.count(guess.count, "repository")
        return guess.isExact
            ? "\(count) in the same folder \(guess.count == 1 ? "is" : "are") there."
            : "It follows the \(count) in \(guess.folder.abbreviatingHome)."
    }

    @ViewBuilder private func visibility(at target: RepositoryTarget) -> some View {
        @Bindable var creation = creation
        FormRow(title: "Visibility") {
            if creation.existing == nil, target.place.visibilities.count > 1 {
                Picker("Visibility", selection: $creation.visibility) {
                    ForEach(target.place.visibilities, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            } else {
                Text(creation.visibility.title)
            }
        } note: {
            Text(creation.visibility.help(on: target.account.kind))
        }
    }

    // MARK: - First commit

    private var sender: some View {
        FormRow(title: "Commits from") {
            Menu {
                if creation.usualIdentity.isComplete {
                    Button("\(creation.usualIdentity.email), as set in git") { creation.choose(nil) }
                }
                ForEach(creation.identities, id: \.self) { identity in
                    Button(identity.email) { creation.choose(identity) }
                }
                Divider()
                Button("Someone Else…") { asksForIdentity = true }
            } label: {
                Text(sending.isComplete ? sending.email : "Choose…")
            }
            .fixedSize()
            .popover(isPresented: $asksForIdentity, arrowEdge: .trailing) {
                IdentityForm(identity: sending, offersEverywhere: false) { identity, _ in
                    creation.choose(identity)
                    asksForIdentity = false
                }
                .padding(16)
                .frame(width: 300)
            }
        } note: {
            if creation.needsIdentity { FormProblem(title: "Git does not know who you are yet") }
        }
    }

    private var sending: GitIdentity { creation.identity ?? creation.usualIdentity }

    @ViewBuilder private var firstCommit: some View {
        @Bindable var creation = creation
        if creation.isEmpty {
            FormRow(title: "First commit") {
                Toggle("A README with the name", isOn: $creation.startsWithReadme)
            } note: {
                if !creation.startsWithReadme { Text("The repository stays empty until you commit something.") }
            }
        } else if creation.needsCommit {
            FormRow(title: "First commit") {
                if let content = creation.content {
                    Text(GitRepository.count(creation.fileCount, "file"))
                    ForEach(content.suspects) { suspect in
                        Toggle(isOn: Binding(
                            get: { creation.leftOut.contains(suspect.id) },
                            set: { if $0 { creation.leftOut.insert(suspect.id) } else { creation.leftOut.remove(suspect.id) } }
                        )) {
                            Text("Leave out ").foregroundStyle(.secondary) + Text(suspect.name)
                        }
                        .help(suspect.reason.help)
                    }
                } else if creation.contentFailure == nil {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("Counting the files").foregroundStyle(.secondary)
                    }
                }
            } note: {
                if creation.content?.suspects.isEmpty == false { Text("What is left out goes into .gitignore.") }
            }
        }
    }

    // MARK: - Buttons

    private var buttons: some View {
        HStack {
            Spacer()
            if creation.steps.isEmpty {
                Button("Cancel", role: .cancel, action: close).keyboardShortcut(.cancelAction)
                Button(creation.target == nil ? "Create" : creation.isNew ? "Create and Publish" : "Publish") { creation.run() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!creation.canRun)
            } else if creation.isRunning {
                Button("Stop", role: .cancel) { creation.stop() }.keyboardShortcut(.cancelAction)
            } else {
                Button("Close", role: .cancel, action: close).keyboardShortcut(.cancelAction)
                Button("Back") { creation.goBack() }
                Button("Try Again") { creation.run() }.keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// What was done, what runs, and what did not work.
private struct CreationSteps: View {
    let creation: RepositoryCreation

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(creation.steps, id: \.self) { step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    glyph(of: step).frame(width: 16)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title(of: step)).foregroundStyle(isAhead(step) ? .secondary : .primary)
                        if step == creation.current {
                            if let failure = creation.failure {
                                FormProblem(
                                    title: failure.title(host: creation.hostTitle),
                                    advice: failure.advice(host: creation.hostTitle), showsSign: false
                                )
                            } else if let progress = creation.progress, creation.isRunning {
                                Text(progress).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
    }

    private func isAhead(_ step: RepositoryCreation.Step) -> Bool {
        !creation.done.contains(step) && step != creation.current
    }

    @ViewBuilder private func glyph(of step: RepositoryCreation.Step) -> some View {
        if creation.done.contains(step) {
            Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).accessibilityLabel("Done")
        } else if step == creation.current, creation.isRunning {
            ProgressView().controlSize(.mini)
        } else if step == creation.current, creation.failure != nil {
            Alarm().accessibilityLabel("Did not work")
        } else if step == creation.current {
            Image(systemName: "pause").font(.system(size: 10)).accessibilityLabel("Stopped")
        } else {
            Image(systemName: "circle").font(.system(size: 9)).foregroundStyle(.tertiary).accessibilityLabel("Not yet")
        }
    }

    private func title(of step: RepositoryCreation.Step) -> String {
        let host = creation.hostTitle
        return switch step {
        case .local: "Create the repository in \(creation.root.abbreviatingHome)"
        case .commit: "Make the first commit"
        case let .group(name): "Create the group “\(name)” on \(host)"
        case .host: "Create the repository on \(host)"
        case .connect: "Connect both"
        case .push: "Push to \(host)"
        }
    }
}

private extension FolderContent.Suspect.Reason {
    var help: String {
        switch self {
        case .made: "Programs download or build it again at any time."
        case .secret: "It can hold passwords or keys."
        case let .large(bytes):
            "It has \(bytes.formatted(.byteCount(style: .file).locale(.interface))). "
                + "GitHub and GitLab take no file above 100 MB."
        case .repository: "It is a repository of its own."
        }
    }
}
