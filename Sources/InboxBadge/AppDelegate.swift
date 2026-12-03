import AppKit
import Observation
import SwiftUI
import InboxUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model: AppModel
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private let mailWindow = MailWindow()
    private var observers: [NSObjectProtocol] = []
    private var iconKey = ""

    init(model: AppModel) {
        self.model = model
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        item.button?.imagePosition = .imageLeading
        statusItem = item
        let host = NSHostingController(rootView: PopoverView(model: model))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.behavior = .transient
        let close: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in self?.popover.performClose(nil) }
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main, using: close))
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main, using: close))
        NSApp.mainMenu = AppMenu.build(target: self)
        model.presentMailWindow = { [weak self] in self?.showMailWindow() }
        mailWindow.onBecomeKey = { [weak self] in self?.model.popoverWillOpen() }
        mailWindow.onClose = { [weak self] in self?.model.windowDidClose() }
        track()
        if model.openWindowAtLaunch { showMailWindow() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMailWindow()
        return false
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let check = NSMenuItem(title: "Check for New Mail", action: #selector(checkNow), keyEquivalent: "")
        check.target = self
        let settings = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: "")
        settings.target = self
        menu.addItem(check)
        menu.addItem(settings)
        return menu
    }

    private func showMailWindow() {
        popover.performClose(nil)
        model.mailWindowVisible = true
        mailWindow.show(model: model)
        model.popoverWillOpen()
    }

    @objc func showSettings() { model.openSettings() }
    @objc func checkNow() { Task { await model.checkNow() } }
    @objc func openSelected() { model.openSelected(model.mailState.selected) }
    @objc func markSelectedRead() {
        if model.isSpamMailbox { model.trashSelected(model.mailState.selected) } else { model.markReadSelected(model.mailState.selected) }
    }
    @objc func trashSelected() { model.trashSelected(model.mailState.selected) }
    @objc func markAllRead() { model.requestMarkAllRead() }
    @objc func toggleReadMail() { model.mailState.unreadOnly.toggle() }
    @objc func openMailbox() { model.openMailboxInGmail() }
    @objc func markAllAccountsRead() { model.markAllReadEverywhere() }
    @objc func notSpamSelected() { model.notSpamSelected(model.mailState.selected) }
    @objc func focusSearch() { mailWindow.focusSearch() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let editing = NSApp.keyWindow?.firstResponder is NSText
        switch item.action {
        case #selector(markSelectedRead):
            item.title = model.isSpamMailbox && mailWindow.isKey ? "Move Spam to Trash" : "Mark as Read"
            return mailWindow.isKey && model.hasVisibleSelection
        case #selector(openSelected):
            return mailWindow.isKey && model.hasVisibleSelection
        case #selector(trashSelected):
            return mailWindow.isKey && model.hasVisibleSelection && !editing
        case #selector(toggleReadMail):
            item.state = model.mailState.unreadOnly ? .off : .on
            return mailWindow.isKey && model.isInboxMailbox
        case #selector(openMailbox):
            return mailWindow.isKey && model.canOpenMailboxInGmail
        case #selector(notSpamSelected):
            return mailWindow.isKey && model.isSpamMailbox && model.hasVisibleSelection
        case #selector(markAllRead), #selector(markAllAccountsRead), #selector(focusSearch):
            return mailWindow.isKey
        default:
            return true
        }
    }

    private func track() {
        withObservationTracking {
            refreshIcon()
        } onChange: { [weak self] in
            Task { @MainActor in self?.track() }
        }
    }

    private func refreshIcon() {
        let unread = model.totalUnread
        let needsSignIn = model.accounts.contains { $0.status == .reauthRequired }
        let key = "\(unread)|\(needsSignIn)"
        guard key != iconKey else { return }
        iconKey = key
        statusItem?.button?.title = unread > 0 ? " \(unread)" : ""
        statusItem?.button?.image = MenuBarIcon.image(dot: needsSignIn ? .systemOrange : (unread > 0 ? .systemRed : nil))
        NSApp.dockTile.badgeLabel = unread > 0 ? "\(unread)" : nil
        statusItem?.button?.setAccessibilityLabel(unread > 0 ? "InboxBadge, \(unread) unread" : "InboxBadge")
    }

    @objc private func togglePopover() {
        guard let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            model.popoverWillOpen()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

enum MenuBarIcon {
    static func image(dot: NSColor?) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        guard let base = NSImage(systemSymbolName: "envelope", accessibilityDescription: "InboxBadge")?
            .withSymbolConfiguration(configuration) else { return nil }
        guard let dot else {
            base.isTemplate = true
            return base
        }
        let size = NSSize(width: base.size.width + 3, height: base.size.height + 3)
        let image = NSImage(size: size, flipped: false) { rect in
            base.draw(in: NSRect(x: 0, y: 0, width: base.size.width, height: base.size.height))
            NSColor.labelColor.setFill()
            NSRect(x: 0, y: 0, width: base.size.width, height: base.size.height).fill(using: .sourceIn)
            dot.setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.maxX - 7, y: rect.maxY - 7, width: 7, height: 7)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}
