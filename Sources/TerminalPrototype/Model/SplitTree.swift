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

    /// Gives every pane in a row or column the same share of it.
    func evenedOut() -> SplitTree {
        guard case var .split(split) = self else { return self }
        let first = split.first.count(along: split.axis)
        split.fraction = CGFloat(first) / CGFloat(first + split.second.count(along: split.axis))
        split.first = split.first.evenedOut()
        split.second = split.second.evenedOut()
        return .split(split)
    }

    /// How many panes lie next to each other along an axis.
    private func count(along axis: Axis) -> Int {
        guard case let .split(split) = self else { return 1 }
        let (first, second) = (split.first.count(along: axis), split.second.count(along: axis))
        return split.axis == axis ? first + second : max(first, second)
    }

    /// Halves side by side go on top of each other where the area is too narrow for both.
    func layout(in area: CGRect, gap: CGFloat, minimumWidth: CGFloat = 0) -> Layout {
        switch self {
        case let .pane(id):
            return Layout(panes: [id: area])
        case let .split(split):
            let axis = Self.axis(of: split, width: area.width, gap: gap, minimumWidth: minimumWidth)
            let length = axis == .sideBySide ? area.width : area.height
            let firstLength = (max(0, length - gap) * split.fraction).rounded()
            let edge: CGRectEdge = axis == .sideBySide ? .minXEdge : .minYEdge
            let (first, rest) = area.divided(atDistance: firstLength, from: edge)
            let (divider, second) = rest.divided(atDistance: gap, from: edge)
            let firstLayout = split.first.layout(in: first, gap: gap, minimumWidth: minimumWidth)
            let secondLayout = split.second.layout(in: second, gap: gap, minimumWidth: minimumWidth)
            return Layout(
                panes: firstLayout.panes.merging(secondLayout.panes) { kept, _ in kept },
                dividers: [Divider(splitID: split.id, axis: axis, frame: divider, area: area)]
                    + firstLayout.dividers + secondLayout.dividers
            )
        }
    }

    /// Shows only the focused pane when the area is too small for all of them.
    func layout(in area: CGRect, gap: CGFloat, minimum: CGSize, focused: UUID) -> Layout {
        fits(area.size, gap: gap, minimum: minimum)
            ? layout(in: area, gap: gap, minimumWidth: minimum.width)
            : SplitTree.pane(focused).layout(in: area, gap: gap)
    }

    /// Counts with even halves, so dragging a divider never hides a pane.
    private func fits(_ size: CGSize, gap: CGFloat, minimum: CGSize) -> Bool {
        guard case let .split(split) = self else { return true }
        var half = size
        switch Self.axis(of: split, width: size.width, gap: gap, minimumWidth: minimum.width) {
        case .sideBySide: half.width = (size.width - gap) / 2
        case .stacked: half.height = (size.height - gap) / 2
        }
        return half.height >= minimum.height
            && split.first.fits(half, gap: gap, minimum: minimum)
            && split.second.fits(half, gap: gap, minimum: minimum)
    }

    private static func axis(of split: Split, width: CGFloat, gap: CGFloat, minimumWidth: CGFloat) -> Axis {
        width < 2 * minimumWidth + gap ? .stacked : split.axis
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

    /// Whether the same panes are split along the same axes, at any size.
    func isArranged(like other: Self) -> Bool {
        panes.keys == other.panes.keys && dividers.map(\.axis) == other.dividers.map(\.axis)
    }

    /// Where a pane that joins a split comes from: the outer edge of its half, past the gap. So the gap to the other
    /// half keeps its size while both move. Nil without a split.
    func entrance(of pane: UUID) -> CGRect? {
        guard let frame = panes[pane],
              let divider = dividers.filter({ $0.area.contains(frame) })
                  .min(by: { $0.area.width * $0.area.height < $1.area.width * $1.area.height })
        else { return nil }
        let gap = divider.frame
        switch divider.axis {
        case .sideBySide:
            let x = frame.minX < gap.minX ? frame.minX - gap.width : frame.maxX + gap.width
            return CGRect(x: x, y: frame.minY, width: 0, height: frame.height)
        case .stacked:
            let y = frame.minY < gap.minY ? frame.minY - gap.height : frame.maxY + gap.height
            return CGRect(x: frame.minX, y: y, width: frame.width, height: 0)
        }
    }
}
