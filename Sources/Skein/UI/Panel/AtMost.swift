import SwiftUI

/// Keeps a view as wide as it needs to be, up to a width. A frame with a maximum always takes all of it.
private struct AtMost: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(
            ProposedViewSize(width: min(proposal.width ?? .infinity, width), height: proposal.height)
        ) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

extension View {
    func atMost(_ width: CGFloat) -> some View { AtMost(width: width) { self } }
}
