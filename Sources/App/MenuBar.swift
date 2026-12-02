import AppKit

/// leitmotif as a small mark in the menu bar, not an icon in the Dock (unless the owner would rather, in
/// Settings): its menu opens the window or its Settings, looks for updates, or quits. Info.plist starts it with
/// no Dock icon (so none flashes up at launch); the Dock's put back here when that's wanted.
@MainActor
final class MenuBar {
    private var item: NSStatusItem?

    func show(inMenuBar: Bool, for app: AppDelegate) {
        NSApp.setActivationPolicy(inMenuBar ? .accessory : .regular)
        if inMenuBar, item == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            // The icon's mark, tinted by macOS for a light or dark menu bar.
            if let url = Bundle.main.url(forResource: "menubar", withExtension: "png"), let mark = NSImage(contentsOf: url) {
                mark.size = NSSize(width: 18, height: 18)
                mark.isTemplate = true
                item.button?.image = mark
            } else {
                item.button?.title = "易"
            }
            item.button?.setAccessibilityLabel("leitmotif")
            let menu = NSMenu()
            for (title, action, key) in [("Open leitmotif", #selector(AppDelegate.showWindow), ""), ("Settings…", #selector(AppDelegate.openSettings(_:)), ","),
                                         ("Check for Updates…", #selector(AppDelegate.checkForUpdates(_:)), "")] {
                menu.addItem(withTitle: title, action: action, keyEquivalent: key).target = app
            }
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit leitmotif", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            item.menu = menu
            self.item = item
        } else if !inMenuBar, let item {
            NSStatusBar.system.removeStatusItem(item)
            self.item = nil
        }
    }
}
