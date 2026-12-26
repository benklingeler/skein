import SwiftUI

/// Its buttons take the first click, also while another window or panel has the keyboard.
final class FirstClickView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
}
