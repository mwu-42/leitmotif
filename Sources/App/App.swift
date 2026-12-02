import AppKit
import Contacts
import os
import SwiftUI

/// The app: the clusters' window, kept up to date from Messages (looked at each second, read when it's
/// changed). Closing the window leaves leitmotif running, so Oyl's snapshot (and the PC page) keep up.
enum LeitmotifApp {
    @MainActor static func run() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.mainMenu = Menus.main()
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let library = Library(runner: Osascript())
    #if !LEITMOTIF_NO_PC
    lazy var web = WebController(library: library)
    lazy var model = AppModel(library: library, web: web)
    #else
    lazy var model = AppModel(library: library)
    #endif
    lazy var panel = PanelController(library: library, model: model)
    private var window: NSWindow?
    private var tick: Timer?
    /// Keeps macOS from napping leitmotif while its window's closed: Oyl's snapshot and the PC page
    /// depend on its looking at Messages each second.
    private var awake: NSObjectProtocol?
    private var resigned: NSObjectProtocol?
    private let menuBar = MenuBar()
    /// Moving between the menu bar and the Dock can put leitmotif behind for a moment: the window stays open.
    private var moving = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "following Messages for the clusters")
        library.audioConverter = Osascript.m4a
        model.showClusters = { [weak self] in self?.showWindow() }
        model.backToNotch = { [weak self] in self?.backToNotch() }
        Swipes.shared.start()
        menuBar.show(inMenuBar: library.menuBar, for: self)
        model.placeChanged = { [weak self] in
            guard let self else { return }
            self.moving = true
            self.menuBar.show(inMenuBar: self.library.menuBar, for: self)
            NSApp.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.moving = false }
        }
        // Clicking off the clusters while they're over Messages (into Messages, or anywhere) puts them away.
        resigned = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, SidebarDock.shared.docked, !self.moving else { return }
                self.backToNotch(activating: false)
            }
        }
        model.panelChanged = { [weak self] in self?.panel.update() }
        // Messages is first read once people's names are in (or not long after), so the snapshot isn't
        // written with numbers and then again with names.
        var ticking = false
        let startTicking = { [weak self] in
            guard let self, !ticking else { return }
            ticking = true
            self.library.refresh(force: true)
            let tick = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.library.refresh() } }
            tick.tolerance = 0.3
            RunLoop.main.add(tick, forMode: .common)
            self.tick = tick
        }
        model.start(then: startTicking)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { startTicking() }
        #if !LEITMOTIF_NO_PC
        web.start()
        #endif
        panel.start()
        // A newer leitmotif looked for once a week: soon after launch, then every few hours to see if it's time.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.model.checkIfDue() }
        let weekly = Timer(timeInterval: 6 * 3600, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.model.checkIfDue() } }
        weekly.tolerance = 600
        RunLoop.main.add(weekly, forMode: .common)
        // How to use it, till it's been read (shown with the window).
        if !library.introduced { model.sheet = .intro }
        // The window once leitmotif is first in front (`applicationDidBecomeActive`): at once when it's opened,
        // but not when it's reopened behind the owner's work (./build.sh --replace), where it would sit over
        // Messages unasked.
        if NSApp.isActive { showWindow() }
    }

    /// The menus' Settings…: the window, on its Settings page.
    @objc func openSettings(_ sender: Any?) {
        showWindow()
        model.settings = true
    }

    /// The menu's Check for Updates…: Settings, looking.
    @objc func checkForUpdates(_ sender: Any?) {
        showWindow()
        model.settings = true
        model.checkForUpdates()
    }

    /// First in front: the window, which hasn't been made yet.
    func applicationDidBecomeActive(_ notification: Notification) {
        if window == nil { showWindow() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Closing the clusters' window (its red button, or ⌘W) goes back to the notch on Messages.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        backToNotch()
        return false
    }

    /// The window put away, and Messages brought forward (unless another app's being clicked into), with the
    /// notch on it.
    func backToNotch(activating: Bool = true) {
        window?.orderOut(nil)
        // Opened again, it's the clusters it shows.
        model.settings = false
        SidebarDock.shared.undock(restore: true)
        model.docked = false
        panel.update()
        guard activating else { return }
        if let messages = NSRunningApplication.runningApplications(withBundleIdentifier: PanelController.messages).first {
            messages.activate()
        } else {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Messages.app"))
        }
    }

    @objc func showWindow() {
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 680),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.title = "leitmotif"
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.minSize = NSSize(width: 240, height: 320)
            window.isReleasedWhenClosed = false
            // Brought up from the menu bar (or the notch), it comes to the desktop you're on, rather than taking you
            // to the one it was last shown on.
            window.collectionBehavior.insert(.moveToActiveSpace)
            window.contentView = NSHostingView(rootView: RootView(model: model, library: library))
            window.setFrameAutosaveName("clusters")
            if !window.setFrameUsingName("clusters") { window.center() }
            window.delegate = self
            self.window = window
        }
        // Over Messages' own list of chats, when Messages is open (and that's wanted).
        if let window { model.docked = SidebarDock.shared.open(window, enabled: library.dock) }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        panel.update()
        // Over Messages only while leitmotif's in front (clicking off puts it away): if macOS didn't bring it
        // forward, it would sit behind Messages with the notch hidden, so it's the notch again.
        if model.docked {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, SidebarDock.shared.docked, !NSApp.isActive else { return }
                self.backToNotch(activating: false)
            }
        }
    }

    func windowDidMove(_ notification: Notification) {
        SidebarDock.shared.moved()
        if model.docked != SidebarDock.shared.docked { model.docked = SidebarDock.shared.docked }
    }
}

/// What the window shows beside the library: permissions, sheets.
@MainActor
final class AppModel: ObservableObject {
    let library: Library
    #if !LEITMOTIF_NO_PC
    /// The PC page (none when drawing the window offscreen).
    let web: WebController?
    #endif
    @Published var contacts: CNAuthorizationStatus
    @Published var sheet: Sheet?
    @Published var renaming: String?
    /// The window shows Settings in place of the clusters.
    @Published var settings = false
    /// Over Messages' list (its own window buttons hidden).
    @Published var docked = false
    /// How the last look for a newer leitmotif went (nil: not looked since launch), and whether it's looking.
    @Published var update: Updates.Outcome?
    @Published var checking = false
    /// The window's note of an update put off ("Later") till the next look.
    @Published var updateLater = false
    /// Brings the clusters' window up (from the panel beside Messages).
    var showClusters: () -> Void = {}
    /// Tells the panel its setting changed.
    var panelChanged: () -> Void = {}
    /// Moves leitmotif between the menu bar and the Dock, as its setting now says.
    var placeChanged: () -> Void = {}
    /// Puts the clusters' window away and goes back to the notch on Messages.
    var backToNotch: () -> Void = {}

    enum Sheet: Identifiable {
        case addChats(cluster: String, sub: String?), chat(String), intro
        var id: String {
            switch self {
            case let .addChats(cluster, sub): return "add-" + cluster + (sub.map { "-" + $0 } ?? "")
            case let .chat(chat): return "chat-" + chat
            case .intro: return "intro"
            }
        }
    }

    private var observers: [Any] = []

    #if !LEITMOTIF_NO_PC
    init(library: Library, web: WebController? = nil, contacts: CNAuthorizationStatus = CNContactStore.authorizationStatus(for: .contacts)) {
        self.library = library
        self.web = web
        self.contacts = contacts
    }
    #else
    init(library: Library, contacts: CNAuthorizationStatus = CNContactStore.authorizationStatus(for: .contacts)) {
        self.library = library
        self.contacts = contacts
    }
    #endif

    func start(then: @escaping () -> Void = {}) {
        loadNames(then: then)
        observers.append(NotificationCenter.default.addObserver(forName: .CNContactStoreDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.loadNames() }
        })
        // Back from System Settings, perhaps having allowed something.
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = CNContactStore.authorizationStatus(for: .contacts)
                if now != self.contacts { self.contacts = now; self.loadNames() }
                // Not before the first read (it waits for names).
                if self.library.state != .unknown, !self.library.readable { self.library.refresh(force: true) }
            }
        })
    }

    /// People's names from Contacts, if it's allowed (never asks: see `allowContacts`); none if it's
    /// been turned off (so they go from the window, the PC page and Oyl's snapshot too).
    func loadNames(then: @escaping () -> Void = {}) {
        contacts = CNContactStore.authorizationStatus(for: .contacts)
        guard contacts == .authorized else {
            library.names = .none
            return then()
        }
        Task.detached(priority: .utility) {
            let names = Self.readContacts()
            await MainActor.run {
                self.library.names = names
                then()
            }
        }
    }

    /// Quits and opens leitmotif again (Full Disk Access counts only from its next start).
    func reopen() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? process.run()
        NSApp.terminate(nil)
    }

    /// Asks for Contacts: only when the owner chooses to.
    func allowContacts() {
        CNContactStore().requestAccess(for: .contacts) { _, _ in
            Task { @MainActor in self.loadNames() }
        }
    }

    nonisolated static func readContacts() -> Names {
        let store = CNContactStore()
        let keys: [CNKeyDescriptor] = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName), CNContactNicknameKey as CNKeyDescriptor,
                                       CNContactOrganizationNameKey as CNKeyDescriptor, CNContactPhoneNumbersKey as CNKeyDescriptor,
                                       CNContactEmailAddressesKey as CNKeyDescriptor]
        var people: [(name: String, handles: [String])] = []
        try? store.enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { contact, _ in
            let full = CNContactFormatter.string(from: contact, style: .fullName) ?? ""
            let name = !full.isEmpty ? full : !contact.nickname.isEmpty ? contact.nickname : contact.organizationName
            people.append((name, contact.phoneNumbers.map { $0.value.stringValue } + contact.emailAddresses.map { $0.value as String }))
        }
        return Names(people)
    }

    /// A group's photo chosen in leitmotif, from a picture on this Mac (as Messages lets one be set).
    func choosePhoto(for chat: Chat) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Choose a photo for “\(chat.name)”"
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if !library.choosePhoto(for: chat.id, from: url) { NSSound.beep() }
    }

    /// Opens the chat in Messages: at its newest message.
    func open(_ chat: Chat) {
        Task {
            if let url = await library.messagesURL(for: chat) {
                NSWorkspace.shared.open(url)
            } else {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Messages.app"))
            }
            // And Messages' list scrolled to it, if that's wanted (and allowed).
            if library.reveal { MessagesSidebar.reveal() }
        }
    }

    /// This build: its version, the commit it was built from, and the folder (a git copy) it was built from,
    /// all written in by build.sh (none when it's drawn offscreen by a bare binary).
    nonisolated static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    nonisolated static let commit = Bundle.main.infoDictionary?["LeitmotifCommit"] as? String
    nonisolated static let source = (Bundle.main.infoDictionary?["LeitmotifSource"] as? String).map { URL(fileURLWithPath: $0, isDirectory: true) }
    private static let log = Logger(subsystem: "local.leitmotif", category: "updates")

    /// Looks for a newer leitmotif now (asked for, or once a week).
    func checkForUpdates() {
        guard let source = Self.source, !checking else { return }
        checking = true
        library.checkedUpdates = Date()
        Task.detached(priority: .utility) {
            let outcome = Updates.check(source)
            await MainActor.run {
                self.checking = false
                self.update = outcome
                self.updateLater = false
                Self.log.notice("Looked for updates: \(String(describing: outcome), privacy: .public)")
            }
        }
    }

    /// Looks if it's been a week (and that's wanted).
    func checkIfDue() { if library.updates, Updates.due(after: library.checkedUpdates) { checkForUpdates() } }

    /// The update, in Terminal where it can be watched: the newest source pulled, built and put in this one's
    /// place (`./build.sh --update`, which quits and reopens leitmotif).
    func runUpdate() {
        guard let source = Self.source else { return }
        let script = FileManager.default.temporaryDirectory.appendingPathComponent("leitmotif-update.command")
        let folder = "'" + source.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let text = "#!/bin/bash\n# leitmotif's update: its newest source, built and put in place of this one.\ncd \(folder) && ./build.sh --update\n"
        do {
            try Data(text.utf8).write(to: script)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        } catch { return Self.log.error("Couldn't write the update's script") }
        NSWorkspace.shared.open(script)
    }

    func openFullDiskAccess() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }

    func openContactsSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts")!)
    }
}

/// The menu bar: the app's, editing (for typing in fields), and the window's.
enum Menus {
    @MainActor static func main() -> NSMenu {
        let bar = NSMenu()
        let app = NSMenu()
        app.addItem(withTitle: "About leitmotif", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(withTitle: "Check for Updates…", action: #selector(AppDelegate.checkForUpdates(_:)), keyEquivalent: "")
        app.addItem(withTitle: "Settings…", action: #selector(AppDelegate.openSettings(_:)), keyEquivalent: ",")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide leitmotif", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit leitmotif", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Clusters", action: #selector(AppDelegate.showWindow), keyEquivalent: "0")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        for (title, menu) in [("leitmotif", app), ("Edit", edit), ("Window", window)] {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = menu
            bar.addItem(item)
        }
        NSApplication.shared.windowsMenu = window
        return bar
    }
}
