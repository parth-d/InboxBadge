import AppKit

@MainActor
enum AppMenu {
    static func build(target: AppDelegate) -> NSMenu {
        let main = NSMenu()
        let name = "InboxBadge"

        func add(_ menu: NSMenu, _ title: String, _ action: Selector?, _ key: String = "",
                 _ flags: NSEvent.ModifierFlags = [.command], target: AnyObject? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = key.isEmpty ? [] : flags
            item.target = target
            menu.addItem(item)
        }

        func submenu(_ title: String, _ build: (NSMenu) -> Void) -> NSMenu {
            let menu = NSMenu(title: title)
            build(menu)
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            holder.submenu = menu
            main.addItem(holder)
            return menu
        }

        _ = submenu(name) { m in
            add(m, "About \(name)", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
            m.addItem(.separator())
            add(m, "Settings…", #selector(AppDelegate.showSettings), ",", target: target)
            m.addItem(.separator())
            add(m, "Hide \(name)", #selector(NSApplication.hide(_:)), "h")
            add(m, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
            add(m, "Show All", #selector(NSApplication.unhideAllApplications(_:)))
            m.addItem(.separator())
            add(m, "Quit \(name)", #selector(NSApplication.terminate(_:)), "q")
        }
        _ = submenu("File") { m in
            add(m, "Open in Gmail", #selector(AppDelegate.openSelected), "o", target: target)
            add(m, "Open Mailbox in Gmail", #selector(AppDelegate.openMailbox), "o", [.command, .shift], target: target)
            m.addItem(.separator())
            add(m, "Close Window", #selector(NSWindow.performClose(_:)), "w")
        }
        _ = submenu("Edit") { m in
            add(m, "Undo", Selector(("undo:")), "z")
            add(m, "Redo", Selector(("redo:")), "z", [.command, .shift])
            m.addItem(.separator())
            add(m, "Cut", #selector(NSText.cut(_:)), "x")
            add(m, "Copy", #selector(NSText.copy(_:)), "c")
            add(m, "Paste", #selector(NSText.paste(_:)), "v")
            add(m, "Select All", #selector(NSText.selectAll(_:)), "a")
            m.addItem(.separator())
            add(m, "Filter Unread", #selector(AppDelegate.focusSearch), "f", target: target)
        }
        _ = submenu("View") { m in
            add(m, "Show/Hide Sidebar", #selector(NSSplitViewController.toggleSidebar(_:)), "s", [.command, .control])
            add(m, "Show Read Mail", #selector(AppDelegate.toggleReadMail), "r", [.command, .shift], target: target)
            m.addItem(.separator())
            add(m, "Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
        }
        _ = submenu("Mailbox") { m in
            add(m, "Check for New Mail", #selector(AppDelegate.checkNow), "r", target: target)
            m.addItem(.separator())
            add(m, "Mark as Read", #selector(AppDelegate.markSelectedRead), "u", [.command, .shift], target: target)
            add(m, "Move to Trash", #selector(AppDelegate.trashSelected), "\u{8}", [.command], target: target)
            m.addItem(.separator())
            add(m, "Not Spam", #selector(AppDelegate.notSpamSelected), "j", [.command, .shift], target: target)
            m.addItem(.separator())
            add(m, "Mark All as Read in This Mailbox", #selector(AppDelegate.markAllRead), "a", [.command, .shift], target: target)
            add(m, "Mark All Accounts as Read", #selector(AppDelegate.markAllAccountsRead), "a", [.command, .option], target: target)
        }
        let window = submenu("Window") { m in
            add(m, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
            add(m, "Zoom", #selector(NSWindow.performZoom(_:)))
            m.addItem(.separator())
            add(m, "Bring All to Front", #selector(NSApplication.arrangeInFront(_:)))
        }
        NSApp.windowsMenu = window
        return main
    }
}
