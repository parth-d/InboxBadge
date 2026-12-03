import AppKit
import SwiftUI

@MainActor
final class MailWindow: NSObject, NSWindowDelegate {
    private static let frameName = "InboxBadgeMailWindow"
    private(set) var window: NSWindow?
    var onBecomeKey: (() -> Void)?
    var onClose: (() -> Void)?

    var isKey: Bool { window != nil && NSApp.keyWindow === window }

    func show(model: AppModel) {
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 620),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "InboxBadge"
            window.isReleasedWhenClosed = false
            window.minSize = NSSize(width: 640, height: 400)
            window.toolbarStyle = .unified
            window.delegate = self
            if !window.setFrameUsingName(Self.frameName) { window.center() }
            window.setFrameAutosaveName(Self.frameName)
            self.window = window
        }
        guard let window else { return }
        if window.contentViewController == nil {
            let frame = window.frame
            let host = NSHostingController(rootView: MailWindowView(model: model))
            host.sizingOptions = []
            window.contentViewController = host
            window.setFrame(frame, display: false)
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func focusSearch() {
        guard let window else { return }
        for item in window.toolbar?.items ?? [] {
            if let search = item as? NSSearchToolbarItem {
                search.beginSearchInteraction()
                return
            }
        }
        log.info("filter field not found in the toolbar")
    }

    func windowDidBecomeKey(_ notification: Notification) {
        onBecomeKey?()
    }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window, !window.isVisible else { return }
            self.onClose?()
            window.contentViewController = nil
            NSApp.setActivationPolicy(.accessory)
        }
    }
}
