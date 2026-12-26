import Foundation
import Observation
import SkeinLink

/// A message about one terminal for Notification Center.
struct Notice: Equatable {
    let pane: UUID
    let title: String
    let subtitle: String
    let body: String
    let playsSound: Bool
}

protocol NoticePresenter: AnyObject {
    func askForPermission()
    func show(_ notice: Notice)
    func withdraw(_ pane: UUID)
    func setBadge(_ count: Int)
    func bounce()
}

/// Watches the panes and decides when the user has to be told that one needs them.
final class AttentionNotifier {
    /// A request of an agent or for a password that was taken care of, whether or not a notice came of it.
    private struct Request {
        let phase: AgentStatus.Phase
        let since: Date
        var wait: Task<Void, Never>?
        var isShown = false

        func matches(_ status: AgentStatus) -> Bool { status.phase == phase && status.since == since }
    }

    /// One for each window.
    private let stores: () -> [WorkspaceStore]
    private let presenter: any NoticePresenter
    private let delay: Duration
    private var requests: [UUID: Request] = [:]
    /// Panes that show a notice a program asked for.
    private var programNotices: Set<UUID> = []
    private var badge = 0
    private var hasAskedForPermission = false

    init(
        stores: @escaping () -> [WorkspaceStore], presenter: any NoticePresenter, delay: Duration = .seconds(1)
    ) {
        self.stores = stores
        self.presenter = presenter
        self.delay = delay
        observe()
    }

    private func store(of pane: UUID) -> WorkspaceStore? {
        stores().first { store in store.panes.contains { $0.id == pane } }
    }

    /// Whether the window with the pane is in front. The sidebar there already shows what a notice would say.
    private func isInFront(_ pane: UUID) -> Bool { store(of: pane)?.isWindowActive == true }

    private func isWatched(_ pane: Pane) -> Bool { store(of: pane.id)?.isWatched(pane) == true }

    /// A program other than Claude asks for a notice. Claude sends its own, which would double ours.
    func programNotified(_ pane: Pane, title: String, body: String) {
        guard pane.agent == nil, !isInFront(pane.id) else { return }
        // The new notice replaces one of an ended session, which must not be withdrawn afterwards.
        requests.removeValue(forKey: pane.id)?.wait?.cancel()
        programNotices.insert(pane.id)
        presenter.show(Notice(
            pane: pane.id, title: title.isEmpty ? pane.displayTitle : title, subtitle: workspaceName(of: pane.id),
            body: body, playsSound: false
        ))
    }

    /// Somebody used the sk command for this, so it also comes while Claude works and from a tab in the background.
    func notified(_ pane: Pane, text: String) {
        guard !isWatched(pane) else { return }
        askForPermissionOnce()
        programNotices.insert(pane.id)
        presenter.show(Notice(
            pane: pane.id, title: pane.displayTitle, subtitle: workspaceName(of: pane.id), body: text, playsSound: true
        ))
    }

    /// In seconds.
    static let longCommand = 15

    /// A command ended while the user did something else. Agents tell about themselves.
    func commandEnded(_ pane: Pane, _ record: CommandRecord) {
        guard pane.settings.notifiesLongCommands, !isWatched(pane), let command = record.command.firstLine,
              let seconds = record.seconds, seconds >= Double(Self.longCommand),
              Agent(rawValue: String(command.prefix { $0 != " " })) == nil
        else { return }
        askForPermissionOnce()
        requests.removeValue(forKey: pane.id)?.wait?.cancel()
        programNotices.insert(pane.id)
        let time = Duration.seconds(seconds).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2)
                .locale(Locale(identifier: "en_US"))
        )
        let result = switch record.exitCode {
        case nil, 0: "Finished"
        case let code?: "Failed with exit code \(code)"
        }
        presenter.show(Notice(
            pane: pane.id, title: command, subtitle: workspaceName(of: pane.id), body: "\(result) after \(time)",
            playsSound: false
        ))
    }

    func bellRang() {
        if !stores().contains(where: \.isWindowActive) { presenter.bounce() }
    }

    /// Notices of the terminals in that window, or of closed ones, have done their job.
    func windowBecameActive() {
        let seen = programNotices.filter { store(of: $0)?.isWindowActive != false }
        seen.forEach(presenter.withdraw)
        programNotices.subtract(seen)
    }

    private func askForPermissionOnce() {
        guard !hasAskedForPermission else { return }
        hasAskedForPermission = true
        presenter.askForPermission()
    }

    private func observe() {
        withObservationTracking {
            update()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private func update() {
        var waiting: [UUID: AgentStatus] = [:]
        var hasStatus = false
        for pane in stores().flatMap(\.panes) {
            guard let status = pane.status else { continue }
            hasStatus = true
            if status.needsAttention { waiting[pane.id] = status }
        }

        // The user is at the Mac when the first session starts.
        if hasStatus { askForPermissionOnce() }
        if waiting.count != badge {
            badge = waiting.count
            presenter.setBadge(badge)
        }
        for (id, request) in requests where waiting[id].map(request.matches) != true {
            request.wait?.cancel()
            if request.isShown { presenter.withdraw(id) }
            requests[id] = nil
        }
        for (id, status) in waiting where requests[id] == nil {
            requests[id] = Request(phase: status.phase, since: status.since, wait: showLater(id))
        }
    }

    /// Waits first, so that a request that is answered at once gives no notice.
    private func showLater(_ id: UUID) -> Task<Void, Never> {
        Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { self?.show(id) }
        }
    }

    private func show(_ id: UUID) {
        guard let store = store(of: id), !store.isWindowActive, let request = requests[id],
              let pane = store.panes.first(where: { $0.id == id }),
              let status = pane.status, status.needsAttention, request.matches(status)
        else { return }
        requests[id]?.isShown = true
        programNotices.remove(id)
        let label = status.label(namesTools: pane.settings.shows(.toolNames))
        presenter.show(Notice(
            pane: id, title: pane.displayTitle, subtitle: workspaceName(of: id),
            body: [label, status.detail].compactMap(\.self).joined(separator: "\n"), playsSound: status.isStuck
        ))
    }

    private func workspaceName(of pane: UUID) -> String {
        store(of: pane)?.workspaces.first { $0.pane(pane) != nil }?.name ?? ""
    }
}
