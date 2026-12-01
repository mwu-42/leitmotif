import AppKit

/// The clusters' window opened over Messages' own list of chats, as if it were Messages' sidebar: on the left
/// of Messages' window, as wide as its list, from just under the strip with Messages' own red, yellow and
/// green buttons (they stay Messages'; its own are hidden) to the window's foot, without a shadow. The list's
/// width and the strip are measured through Accessibility when it's allowed (else a sidebar's usual sizes).
/// Clicking off it closes it (`AppDelegate`), showing Messages' own list again, so while it's there leitmotif is
/// the app in front and its window is over Messages' without floating or following it (Messages' window can't
/// be moved without the click that closes it). Dragging it off makes it an ordinary window. Messages' window
/// comes from the window list, which needs no permission.
@MainActor
final class SidebarDock {
    static let shared = SidebarDock()
    /// A sidebar's usual width, when Messages' list can't be measured.
    static let usual: CGFloat = 320
    /// The strip along Messages' top with its buttons, when it can't be measured.
    static let usualTop: CGFloat = 52

    /// Over Messages.
    private(set) var docked = false
    private weak var window: NSWindow?
    private var width = SidebarDock.usual
    private var top = SidebarDock.usualTop
    /// Moving it ourselves (so it isn't taken for the owner dragging it off), and where we put it.
    private var placing = false
    private var placed: NSRect?
    private var autosave = ""
    /// Where the window was before it was put over Messages (it goes back there when it's closed).
    private var ownFrame: NSRect?

    /// Opens `window` over Messages' list if Messages' window is on screen; false (and nothing done) otherwise.
    func open(_ window: NSWindow, enabled: Bool) -> Bool {
        guard enabled, let messages = NSRunningApplication.runningApplications(withBundleIdentifier: PanelController.messages).first,
              let frame = PanelController.messagesWindow(messages.processIdentifier) else {
            undock()
            return false
        }
        self.window = window
        if !docked {
            docked = true
            autosave = window.frameAutosaveName
            ownFrame = window.frame
            window.setFrameAutosaveName("")
            window.hasShadow = false
            Self.buttons(of: window, hidden: true)
            width = Self.usual
            top = Self.usualTop
            let pid = messages.processIdentifier
            // The list's own width and Messages' strip, once Accessibility says them.
            Task.detached(priority: .userInitiated) {
                let measured = MessagesSidebar.measure(pid)
                guard measured.width != nil || measured.top != nil else { return }
                await MainActor.run {
                    guard self.docked, let frame = PanelController.messagesWindow(pid) else { return }
                    self.width = measured.width ?? self.width
                    self.top = measured.top ?? self.top
                    self.place(over: frame)
                }
            }
        }
        place(over: frame)
        return true
    }

    /// Back to an ordinary window: dragged off (where it was dropped), or closed (`restore`: back to its own
    /// place, so the next time it opens away from Messages it's where it was).
    func undock(restore: Bool = false) {
        guard docked else { return }
        docked = false
        guard let window else { return }
        window.hasShadow = true
        Self.buttons(of: window, hidden: false)
        if restore, let ownFrame {
            placing = true
            window.setFrame(ownFrame, display: false)
            placing = false
        }
        if !autosave.isEmpty { window.setFrameAutosaveName(autosave) }
    }

    /// The window moved: by us, or by the owner (then it's theirs to place).
    func moved() { if docked, !placing, let window, window.frame.origin != placed?.origin { undock() } }

    private static func buttons(of window: NSWindow, hidden: Bool) {
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { window.standardWindowButton(kind)?.isHidden = hidden }
    }

    private func place(over frame: NSRect) {
        guard let window else { return }
        let target = NSRect(x: frame.minX, y: frame.minY, width: min(width, frame.width - 160), height: frame.height - top)
        guard window.frame != target else { return }
        placed = target
        placing = true
        window.setFrame(target, display: true)
        placing = false
    }
}
