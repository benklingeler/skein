import CoreGraphics
import Foundation
import Testing
@testable import TerminalPrototype

struct SplitTreeTests {
    private let a = UUID()
    private let b = UUID()
    private let c = UUID()
    private let area = CGRect(x: 0, y: 0, width: 208, height: 108)

    /// a on the left, b above c on the right.
    private var tree: SplitTree {
        SplitTree.pane(a)
            .splitting(a, along: .sideBySide, adding: b)
            .splitting(b, along: .stacked, adding: c)
    }

    @Test func panesFillTheAreaWithoutOverlap() {
        let layout = tree.layout(in: area, gap: 8)
        #expect(layout.panes[a] == CGRect(x: 0, y: 0, width: 100, height: 108))
        #expect(layout.panes[b] == CGRect(x: 108, y: 0, width: 100, height: 50))
        #expect(layout.panes[c] == CGRect(x: 108, y: 58, width: 100, height: 50))
        #expect(layout.dividers.map(\.frame) == [
            CGRect(x: 100, y: 0, width: 8, height: 108),
            CGRect(x: 108, y: 50, width: 100, height: 8),
        ])
    }

    @Test func removingAPaneGivesItsSpaceToTheSibling() throws {
        let remaining = try #require(tree.removing(b))
        #expect(remaining.paneIDs == [a, c])
        #expect(remaining.layout(in: area, gap: 8).panes[c] == CGRect(x: 108, y: 0, width: 100, height: 108))
    }

    @Test func removingTheLastPaneLeavesNothing() {
        #expect(SplitTree.pane(a).removing(a) == nil)
    }

    @Test func resizingChangesOnlyThatSplit() throws {
        let tree = tree
        guard case let .split(outer) = tree else { return #expect(Bool(false)) }
        let layout = tree.resizing(outer.id, to: 0.25).layout(in: area, gap: 8)
        #expect(layout.panes[a]?.width == 50)
        #expect(layout.panes[b]?.height == 50)
    }

    @Test func eveningOutGivesEachColumnTheSameShare() throws {
        let d = UUID()
        var tree = tree.splitting(a, along: .sideBySide, adding: d)
        guard case let .split(outer) = tree else { return #expect(Bool(false)) }
        tree = tree.resizing(outer.id, to: 0.2).evenedOut()
        let layout = tree.layout(in: CGRect(x: 0, y: 0, width: 300, height: 100), gap: 0)
        #expect([a, d, b, c].map { layout.panes[$0]?.width } == [100, 100, 100, 100])
        #expect([a, d, b, c].map { layout.panes[$0]?.height } == [100, 100, 50, 50])
    }

    @Test func findsTheNeighborInEachDirection() {
        let layout = tree.layout(in: area, gap: 8)
        #expect(layout.neighbor(of: b, toward: .left) == a)
        #expect(layout.neighbor(of: b, toward: .down) == c)
        #expect(layout.neighbor(of: c, toward: .up) == b)
        #expect(layout.neighbor(of: a, toward: .left) == nil)
        #expect([b, c].contains(layout.neighbor(of: a, toward: .right)))
    }

    @Test func aNarrowAreaStacksTheHalvesAndASmallOneShowsTheFocusedPane() {
        func layout(_ width: CGFloat, _ height: CGFloat) -> SplitTree.Layout {
            tree.layout(
                in: CGRect(x: 0, y: 0, width: width, height: height), gap: 8,
                minimum: CGSize(width: 220, height: 110), focused: b
            )
        }
        #expect(layout(448, 400).dividers.map(\.axis) == [.sideBySide, .stacked])
        #expect(layout(447, 500).dividers.map(\.axis) == [.stacked, .stacked])
        #expect(layout(447, 500).panes[a] == CGRect(x: 0, y: 0, width: 447, height: 246))
        #expect(layout(447, 300) == .init(panes: [b: CGRect(x: 0, y: 0, width: 447, height: 300)]))
    }

    @Test func aNewPaneComesFromTheOuterEdgeOfItsHalf() {
        let layout = tree.layout(in: area, gap: 8)
        #expect(layout.entrance(of: a) == CGRect(x: -8, y: 0, width: 0, height: 108))
        #expect(layout.entrance(of: b) == CGRect(x: 108, y: -8, width: 100, height: 0))
        #expect(layout.entrance(of: c) == CGRect(x: 108, y: 116, width: 100, height: 0))
        #expect(SplitTree.pane(a).layout(in: area, gap: 8).entrance(of: a) == nil)
    }

    @Test func anotherSizeIsTheSameArrangementAndAnotherAxisIsNot() {
        func layout(_ width: CGFloat) -> SplitTree.Layout {
            tree.layout(
                in: CGRect(x: 0, y: 0, width: width, height: 500), gap: 8,
                minimum: CGSize(width: 220, height: 110), focused: b
            )
        }
        #expect(layout(500).isArranged(like: layout(600)))
        #expect(!layout(500).isArranged(like: layout(400)))
        #expect(!layout(500).isArranged(like: SplitTree.pane(a).layout(in: area, gap: 8)))
    }

    @Test func tooSmallAnAreaGivesNoNegativeSizes() {
        let layout = tree.layout(in: CGRect(x: 0, y: 0, width: 4, height: 4), gap: 8)
        #expect(layout.panes.values.allSatisfy { $0.width >= 0 && $0.height >= 0 })
    }
}
