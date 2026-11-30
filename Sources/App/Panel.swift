import AppKit
import SwiftUI

/// The boards beside Apple's Messages window, following it: shown while Messages is the app in front,
/// beside its window (to the right, or the left when there's no room), and gone otherwise. Messages'
/// window is found in the window list, whose frames need no permission (only titles would). A
/// non-activating panel, so clicking a chat in it leaves Messages in front and opens the chat there.
@MainActor
final class PanelController {
    static let messages = "com.apple.MobileSMS"
    static let width: CGFloat = 250
    static let gap: CGFloat = 8

    private let library: Library
    private let model: AppModel
    private var panel: NSPanel?
    private var following: Timer?
    private var observers: [Any] = []

    init(library: Library, model: AppModel) {
        self.library = library
        self.model = model
    }

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            })
        }
        update()
    }

    /// Following Messages while it's in front (ten times a second, as its window may be dragged), and
    /// still otherwise.
    func update() {
        let front = NSWorkspace.shared.frontmostApplication
        guard library.panel, front?.bundleIdentifier == Self.messages, let pid = front?.processIdentifier else {
            following?.invalidate()
            following = nil
            panel?.orderOut(nil)
            return
        }
        if following == nil {
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.follow(pid) } }
            timer.tolerance = 0.03
            RunLoop.main.add(timer, forMode: .common)
            following = timer
        }
        follow(pid)
    }

    private func follow(_ pid: pid_t) {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid, let window = Self.messagesWindow(pid) else {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier != pid { update() } else { panel?.orderOut(nil) }
            return
        }
        guard let frame = Beside.place(width: Self.width, gap: Self.gap, beside: window, screens: NSScreen.screens.map(\.visibleFrame)) else {
            panel?.orderOut(nil)
            return
        }
        let panel = self.panel ?? make()
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func make() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 400),
                            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .utilityWindow], backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { panel.standardWindowButton(button)?.isHidden = true }
        panel.isMovable = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: PanelView(model: model, library: library))
        self.panel = panel
        return panel
    }

    /// Messages' main window, in AppKit's coordinates (from the bottom left of the main screen): its
    /// biggest ordinary window on screen (not its Settings window, or a sheet), big enough to be the
    /// conversation window.
    static func messagesWindow(_ pid: pid_t) -> NSRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        let primary = NSScreen.screens.first?.frame.height ?? 0
        var best: CGRect?
        for info in list {
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid, info[kCGWindowLayer as String] as? Int == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let cg = CGRect(dictionaryRepresentation: bounds as CFDictionary), cg.width >= 300, cg.height >= 200 else { continue }
            if best.map({ cg.width * cg.height > $0.width * $0.height }) ?? true { best = cg }
        }
        return best.map { NSRect(x: $0.minX, y: primary - $0.maxY, width: $0.width, height: $0.height) }
    }
}

/// The boards, one under another, small enough to sit beside Messages.
struct PanelView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: Library

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("leitmotif").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Button { model.showBoards() } label: { Image(systemName: "rectangle.split.3x1") }
                    .buttonStyle(.borderless).help("Show the boards' window").accessibilityLabel("Show the boards' window")
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !library.readable {
                        Text("leitmotif can't read Messages yet: it needs Full Disk Access.").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    if library.store.boards.isEmpty {
                        Text("No boards yet. Make one in leitmotif's window.").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    ForEach(library.store.boards) { board in
                        let chats = library.chats(on: board)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack {
                                Text(board.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                Spacer()
                                let unread = chats.reduce(0) { $0 + $1.unread }
                                if unread > 0 { Count(unread) }
                            }
                            .padding(.horizontal, 6)
                            .padding(.bottom, 2)
                            ForEach(chats) { chat in PanelRow(model: model, chat: chat) }
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(.regularMaterial)
    }
}

struct PanelRow: View {
    @ObservedObject var model: AppModel
    let chat: Chat
    @Local private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(chat.unread > 0 ? Theme.unread : .clear).frame(width: 7, height: 7)
            Text(chat.name).font(.system(size: 12, weight: chat.unread > 0 ? .semibold : .regular)).lineLimit(1)
            Spacer(minLength: 4)
            if chat.unread > 0 { Count(chat.unread) }
        }
        .padding(.horizontal, 6)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? Color.primary.opacity(0.07) : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { model.open(chat) }
        .help("Open in Messages")
        .contextMenu {
            Button("Open in Messages") { model.open(chat) }
            Button("Reply in leitmotif…") {
                model.showBoards()
                model.sheet = .chat(chat.id)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chat.name + (chat.unread > 0 ? ", \(chat.unread) new" : ""))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.open(chat) }
    }
}
