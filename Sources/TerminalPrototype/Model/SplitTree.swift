import CoreGraphics
import Foundation

/// The arrangement of panes in a tab: a pane, or two halves that are split again.
indirect enum SplitTree: Codable, Equatable {
    case pane(UUID)
    case split(Split)

    enum Axis: Codable, Equatable {
        case sideBySide
        case stacked
    }

    enum Direction {
        case left, right, up, down
    }

    struct Split: Codable, Equatable {
        let id: UUID
        let axis: Axis
        var fraction: CGFloat
        var first: SplitTree
        var second: SplitTree
    }

    struct Divider: Equatable {
        let splitID: UUID
        let axis: Axis
        let frame: CGRect
        let area: CGRect
    }

    struct Layout: Equatable {
        var panes: [UUID: CGRect] = [:]
        var dividers: [Divider] = []
    }

    var paneIDs: [UUID] {
        switch self {
        case let .pane(id): [id]
        case let .split(split): split.first.paneIDs + split.second.paneIDs
        }
    }

    func splitting(_ target: UUID, along axis: Axis, adding new: UUID) -> SplitTree {
        switch self {
        case let .pane(id):
            guard id == target else { return self }
            return .split(Split(id: UUID(), axis: axis, fraction: 0.5, first: self, second: .pane(new)))
        case var .split(split):
            split.first = split.first.splitting(target, along: axis, adding: new)
            split.second = split.second.splitting(target, along: axis, adding: new)
            return .split(split)
        }
    }

    func removing(_ target: UUID) -> SplitTree? {
        switch self {
        case let .pane(id):
            return id == target ? nil : self
        case var .split(split):
            guard let first = split.first.removing(target) else { return split.second }
            guard let second = split.second.removing(target) else { return first }
            split.first = first
            split.second = second
            return .split(split)
        }
    }

    func resizing(_ splitID: UUID, to fraction: CGFloat) -> SplitTree {
        guard case var .split(split) = self else { return self }
        if split.id == splitID {
            split.fraction = fraction
        } else {
            split.first = split.first.resizing(splitID, to: fraction)
            split.second = split.second.resizing(splitID, to: fraction)
        }
        return .split(split)
    }

    func layout(in area: CGRect, gap: CGFloat) -> Layout {
        switch self {
        case let .pane(id):
            return Layout(panes: [id: area])
        case let .split(split):
            let length = split.axis == .sideBySide ? area.width : area.height
            let firstLength = (max(0, length - gap) * split.fraction).rounded()
            let edge: CGRectEdge = split.axis == .sideBySide ? .minXEdge : .minYEdge
            let (first, rest) = area.divided(atDistance: firstLength, from: edge)
            let (divider, second) = rest.divided(atDistance: gap, from: edge)
            let firstLayout = split.first.layout(in: first, gap: gap)
            let secondLayout = split.second.layout(in: second, gap: gap)
            return Layout(
                panes: firstLayout.panes.merging(secondLayout.panes) { kept, _ in kept },
                dividers: [Divider(splitID: split.id, axis: split.axis, frame: divider, area: area)]
                    + firstLayout.dividers + secondLayout.dividers
            )
        }
    }
}

extension SplitTree.Layout {
    /// The nearest pane in a direction, preferring the one that shares the longest edge.
    func neighbor(of pane: UUID, toward direction: SplitTree.Direction) -> UUID? {
        guard let origin = panes[pane] else { return nil }
        let candidates = panes.compactMap { id, frame -> (id: UUID, distance: CGFloat, overlap: CGFloat)? in
            guard id != pane else { return nil }
            let distance: CGFloat
            let overlap: CGFloat
            switch direction {
            case .left: distance = origin.minX - frame.maxX
            case .right: distance = frame.minX - origin.maxX
            case .up: distance = origin.minY - frame.maxY
            case .down: distance = frame.minY - origin.maxY
            }
            switch direction {
            case .left, .right: overlap = min(origin.maxY, frame.maxY) - max(origin.minY, frame.minY)
            case .up, .down: overlap = min(origin.maxX, frame.maxX) - max(origin.minX, frame.minX)
            }
            return distance >= 0 && overlap > 0 ? (id, distance, overlap) : nil
        }
        return candidates.min { ($0.distance, -$0.overlap) < ($1.distance, -$1.overlap) }?.id
    }
}
