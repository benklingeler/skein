import AppKit
import SwiftUI

/// The terminals with the bar below them, as far as the user wants one. It takes the place of the gap there.
final class BarArea: NSView {
    private let paneArea: PaneAreaView
    private let bar: NSView
    private let settings: AppSettings

    init(_ paneArea: PaneAreaView, bar: GitBar, settings: AppSettings) {
        self.paneArea = paneArea
        self.settings = settings
        let hosting = FirstClickView(rootView: bar)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        self.bar = hosting
        super.init(frame: .zero)
        addSubview(paneArea)
        addSubview(hosting)
        observe()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("not used") }

    private func observe() {
        let isShown = withObservationTracking { settings.showsStatusBar } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        guard isShown == bar.isHidden || paneArea.isAboveBar != isShown else { return }
        paneArea.rememberPlaces()
        bar.isHidden = !isShown
        paneArea.isAboveBar = isShown
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let height = bar.isHidden ? 0 : GitBar.height
        bar.frame = CGRect(x: 0, y: 0, width: bounds.width, height: height)
        paneArea.frame = CGRect(x: 0, y: height, width: bounds.width, height: max(0, bounds.height - height))
    }
}
