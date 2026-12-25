import Foundation

/// What was closed, to open it again. The last one comes first.
struct ClosedPlaces {
    struct ClosedPane {
        let pane: Pane.Saved
        let output: String?
        let workspace: UUID
        /// The tab as it was before.
        let tab: Workspace.Tab
        let index: Int
    }

    struct ClosedWorkspace {
        let entry: WorkspaceStore.Saved.Entry
        let outputs: [UUID: String]
        let index: Int
    }

    enum Place {
        case pane(ClosedPane)
        case workspace(ClosedWorkspace)
    }

    private static let limit = 20
    private var places: [Place] = []

    var last: Place? { places.last }

    mutating func add(_ place: Place) {
        places.append(place)
        if places.count > Self.limit { places.removeFirst() }
    }

    mutating func takeLast() -> Place? { places.popLast() }
}
