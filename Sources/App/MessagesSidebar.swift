import AppKit
import ApplicationServices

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

    /// Scrolls Messages' list to its selected conversation, trying for a couple of seconds while Messages
    /// opens the chat and selects it. Off the main thread (another app's Accessibility can be slow).
    static func reveal() {
        guard allowed, let messages = NSRunningApplication.runningApplications(withBundleIdentifier: PanelController.messages).first else { return }
        let pid = messages.processIdentifier
        DispatchQueue.global(qos: .userInitiated).async {
            for wait in [0.5, 0.6, 0.9] {
                Thread.sleep(forTimeInterval: wait)
                if scrollToSelected(pid) { return }
            }
        }
    }

    /// The selected row in the window's lists (the sidebar is the leftmost), scrolled into view.
    private static func scrollToSelected(_ pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let window = element(app, kAXFocusedWindowAttribute) ?? elements(app, kAXWindowsAttribute).first else { return false }
        let lists = find(in: window, depth: 9, stoppingAtMatches: true) { [kAXTableRole, kAXOutlineRole, kAXListRole, "AXCollection"].contains(role(of: $0)) }
            .sorted { (position(of: $0)?.x ?? .infinity) < (position(of: $1)?.x ?? .infinity) }
        for list in lists {
            let selected = elements(list, kAXSelectedRowsAttribute) + elements(list, kAXSelectedChildrenAttribute)
            let row = selected.first ?? find(in: list, depth: 3) { value(of: $0, kAXSelectedAttribute) as? Bool == true }.first
            if let row, AXUIElementPerformAction(row, "AXScrollToVisible" as CFString) == .success { return true }
        }
        return false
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

    private static func position(of element: AXUIElement) -> CGPoint? {
        guard let value = value(of: element, kAXPositionAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value as! AXValue, .cgPoint, &point) ? point : nil
    }

    /// Elements under `root` (breadth first, `depth` levels down at most) that `match`; with
    /// `stoppingAtMatches`, not looking inside one (a list's thousands of rows aren't walked).
    private static func find(in root: AXUIElement, depth: Int, stoppingAtMatches: Bool = false, _ match: (AXUIElement) -> Bool) -> [AXUIElement] {
        var found: [AXUIElement] = [], level = [root]
        for _ in 0..<depth where !level.isEmpty {
            let next = level.flatMap { elements($0, kAXChildrenAttribute) }
            let hits = next.filter(match)
            found += hits
            level = stoppingAtMatches ? next.filter { !match($0) } : next
        }
        return found
    }
}
