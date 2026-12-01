import AppKit
import ApplicationServices
import os

/// Messages' list of conversations (its sidebar), scrolled to the chat leitmotif just opened there, so it can
/// be seen where it is. Messages has no way to ask for that, so it's done through Accessibility (the owner
/// allows it in Privacy & Security; leitmotif only asks when they choose to): the list's selected row is told
/// to scroll itself into view.
enum MessagesSidebar {
    /// Allowed to use Accessibility. Looking never asks.
    static var allowed: Bool { AXIsProcessTrusted() }

    /// macOS's own question: may leitmotif use Accessibility? Only when the owner chooses to be asked.
    static func ask() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
    }

    /// How the last try went, in words (never a name): for Settings, and leitmotif's log.
    enum Outcome: String, Sendable {
        case notAllowed = "leitmotif isn't allowed to use Accessibility yet"
        case noMessages = "Messages wasn't running"
        case noWindow = "Messages had no window open"
        case noList = "couldn't find Messages' list of chats"
        case noSelection = "couldn't find the opened chat in Messages' list"
        case wouldntScroll = "Messages' list wouldn't scroll to it"
        case scrolled = "scrolled Messages' list to it"
    }

    @MainActor static var last: Outcome?
    private static let log = Logger(subsystem: "local.leitmotif", category: "sidebar")

    /// Scrolls Messages' list to its selected conversation, trying for a couple of seconds while Messages
    /// opens the chat and selects it. Off the main thread (another app's Accessibility can be slow).
    @MainActor static func reveal() {
        guard allowed else { return report(.notAllowed) }
        guard let messages = NSRunningApplication.runningApplications(withBundleIdentifier: PanelController.messages).first else { return report(.noMessages) }
        let pid = messages.processIdentifier
        DispatchQueue.global(qos: .userInitiated).async {
            var outcome = Outcome.noWindow
            for wait in [0.5, 0.6, 0.9] {
                Thread.sleep(forTimeInterval: wait)
                outcome = scrollToSelected(pid)
                if outcome == .scrolled { break }
            }
            let done = outcome
            DispatchQueue.main.async { MainActor.assumeIsolated { report(done) } }
        }
    }

    @MainActor private static func report(_ outcome: Outcome) {
        last = outcome
        log.notice("Scrolling Messages' list: \(outcome.rawValue, privacy: .public)")
    }

    /// The selected chat in the window's lists (the sidebar is the leftmost), scrolled into view: as the list
    /// reports it selected, or (a Catalyst list may not) the item within it that says it's selected.
    private static func scrollToSelected(_ pid: pid_t) -> Outcome {
        guard let window = window(pid) else { return .noWindow }
        let lists = lists(in: window)
        guard !lists.isEmpty else { return .noList }
        var sawSelection = false
        for list in lists {
            let selected = elements(list, kAXSelectedRowsAttribute) + elements(list, kAXSelectedChildrenAttribute)
                + find(in: list, depth: 4) { value(of: $0, kAXSelectedAttribute) as? Bool == true }
            for row in selected {
                sawSelection = true
                // The row itself, or (if it won't) what's inside it.
                for target in [row] + elements(row, kAXChildrenAttribute).prefix(2) where AXUIElementPerformAction(target, "AXScrollToVisible" as CFString) == .success {
                    return .scrolled
                }
            }
        }
        return sawSelection ? .wouldntScroll : .noSelection
    }

    /// How far Messages' list of chats reaches across its window (from the window's left edge), and how tall
    /// the strip along the window's top that holds its own buttons is, if Accessibility is allowed and they can
    /// be found. Slow: off the main thread.
    static func measure(_ pid: pid_t) -> (width: CGFloat?, top: CGFloat?) {
        guard allowed, let window = window(pid), let corner = position(of: window) else { return (nil, nil) }
        var top: CGFloat?
        // The buttons sit in the middle of the strip.
        if let close = element(window, kAXCloseButtonAttribute), let y = position(of: close)?.y, let size = size(of: close) {
            let strip = 2 * (y - corner.y) + size.height
            if strip > 20, strip < 120 { top = strip }
        }
        guard let list = lists(in: window).first, let x = position(of: list)?.x, let size = size(of: list) else { return (nil, top) }
        let reach = x + size.width - corner.x
        return (reach > 120 ? reach : nil, top)
    }

    /// Messages' window (the focused one, or its first), asked with a short timeout.
    private static func window(_ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        return element(app, kAXFocusedWindowAttribute) ?? elements(app, kAXWindowsAttribute).first
    }

    /// The window's lists, leftmost (the sidebar) first.
    private static func lists(in window: AXUIElement) -> [AXUIElement] {
        find(in: window, depth: 12, stoppingAtMatches: true) { [kAXTableRole, kAXOutlineRole, kAXListRole, "AXCollection"].contains(role(of: $0)) }
            .map { ($0, position(of: $0)?.x ?? .infinity) }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    private static func size(of element: AXUIElement) -> CGSize? { geometry(element, kAXSizeAttribute, .cgSize, CGSize.zero) }
    private static func position(of element: AXUIElement) -> CGPoint? { geometry(element, kAXPositionAttribute, .cgPoint, CGPoint.zero) }

    private static func geometry<T: BitwiseCopyable>(_ element: AXUIElement, _ attribute: String, _ type: AXValueType, _ empty: T) -> T? {
        guard let value = value(of: element, attribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var result = empty
        return AXValueGetValue(value as! AXValue, type, &result) ? result : nil
    }

    private static func value(of element: AXUIElement, _ attribute: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = value(of: element, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        (value(of: element, attribute) as? [AnyObject] ?? []).compactMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
    }

    private static func role(of element: AXUIElement) -> String { value(of: element, kAXRoleAttribute) as? String ?? "" }

    /// Elements under `root` (breadth first, `depth` levels down at most) that `match`; with
    /// `stoppingAtMatches`, not looking inside one (a list's thousands of rows aren't walked).
    private static func find(in root: AXUIElement, depth: Int, stoppingAtMatches: Bool = false, _ match: (AXUIElement) -> Bool) -> [AXUIElement] {
        var found: [AXUIElement] = [], level = [root]
        for _ in 0..<depth where !level.isEmpty {
            var next: [AXUIElement] = []
            // Each asked once (each ask is a round trip to Messages).
            for child in level.flatMap({ elements($0, kAXChildrenAttribute) }) {
                if match(child) {
                    found.append(child)
                    if stoppingAtMatches { continue }
                }
                next.append(child)
            }
            level = next
        }
        return found
    }
}
