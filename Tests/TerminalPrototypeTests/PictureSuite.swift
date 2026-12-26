import AppKit
@preconcurrency import ScreenCaptureKit
import SwiftUI
import Testing
@testable import TerminalPrototype

/// A suite that draws parts of the app into the folder WINDOW_PICTURES, for someone to look at.
protocol PictureSuite {}

extension PictureSuite {
    nonisolated static var folder: String? { ProcessInfo.processInfo.environment["WINDOW_PICTURES"] }

    func saveCard(_ card: some View, in appearance: NSAppearance?, _ name: String) async throws {
        let content = NSHostingView(rootView: card.background(Color.brandSelection))
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: NSSize(width: 300, height: 100)),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = content
        window.orderBack(nil)
        try await Task.sleep(for: .seconds(1))
        window.setContentSize(content.fittingSize)
        try await save(window, name)
        window.close()
    }

    /// Puts a window on the screen, or there is no picture of it, but behind the desktop, where nobody sees it.
    func showBehindDesktop(_ window: NSWindow) throws {
        let level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        for part in [window] + (window.childWindows ?? []) { part.level = level }
        window.setFrameOrigin(try #require(NSScreen.main).frame.origin)
        window.orderFront(nil)
    }

    /// Takes the picture that the window server has, with the panels and the sheet that hang on the window. Windows of
    /// the own process need no permission for that.
    func save(_ window: NSWindow, _ name: String) async throws {
        // A sheet grows out of a window that is on the screen already.
        let hasSheet = window.attachedSheet != nil
        let place = window.frame.origin
        if !hasSheet { try showBehindDesktop(window) }
        // Out of sight again, or the next panel would open in front of everything.
        defer { if !hasSheet { window.setFrameOrigin(place) } }
        try await Task.sleep(for: .seconds(hasSheet ? 1.5 : 0.5))

        let number = CGWindowID(window.windowNumber)
        let windows = try await SCShareableContent.currentProcess.windows
        let filter = SCContentFilter(desktopIndependentWindow: try #require(windows.first { $0.windowID == number }))
        let configuration = SCStreamConfiguration()
        configuration.width = Int(filter.contentRect.width * 2)
        configuration.height = Int(filter.contentRect.height * 2)
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        let folder = try #require(Self.folder)
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
            .write(to: URL(filePath: folder).appending(path: "\(name).png"))
    }
}
