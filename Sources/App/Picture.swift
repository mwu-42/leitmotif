import AppKit
import SwiftUI

/// `leitmotif __snapshot <file.png> [clusters|settings|intro|add:<n>|chat:<n>|notch|notch-popped|notch-open|notch-spread|notch-drag|notch-drop] [dark] [contacts]`: draws the window (or
/// a sheet) into a picture without showing anything: no Dock icon, no window on screen, nothing brought
/// forward. Only with a scratch `LEITMOTIF_HOME` and a synthetic `LEITMOTIF_CHATDB` (make one with
/// `build/test/leitmotif-tests --demo`). Never asks for Contacts or sends anything.
enum Picture {
    static func run(_ arguments: [String]) -> Int32 {
        guard Paths.isScratch, let db = ProcessInfo.processInfo.environment["LEITMOTIF_CHATDB"], !db.contains("/Library/Messages"),
              let file = arguments.first else {
            FileHandle.standardError.write(Data("leitmotif: __snapshot needs a scratch LEITMOTIF_HOME and LEITMOTIF_CHATDB, and a file\n".utf8))
            return 2
        }
        let mode = arguments.dropFirst().first { !["dark", "contacts", "swiped", "narrow"].contains($0) } ?? "clusters"
        return MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            app.appearance = NSAppearance(named: arguments.contains("dark") ? .darkAqua : .aqua)
            let library = Library(runner: DryRun())
            library.refresh(force: true)
            RunLoop.main.run(until: Date().addingTimeInterval(1))
            #if !LEITMOTIF_NO_PC
            if mode == "web" || mode == "web-chat" {
                return WebPicture.run(library: library, file: file, chat: mode == "web-chat", dark: arguments.contains("dark"))
            }
            #endif
            let model = AppModel(library: library, contacts: arguments.contains("contacts") ? .notDetermined : .authorized)
            let root: AnyView
            var afterLayout: (() -> Void)?
            var settle: TimeInterval = 1
            var size = NSSize(width: 1100, height: 640)
            switch mode {
            case "settings":
                // The window's Settings page ("narrow": as wide as Messages' list, over it).
                model.settings = true
                model.docked = arguments.contains("narrow")
                root = AnyView(RootView(model: model, library: library))
                size = NSSize(width: model.docked ? SidebarDock.usual : 520, height: 700)
            case "intro":
                root = AnyView(Intro(library: library))
                size = NSSize(width: 300, height: 300)
            case let add where add.hasPrefix("add:"):
                let index = Int(add.dropFirst(4)) ?? 0
                guard library.store.clusters.indices.contains(index) else { return 2 }
                root = AnyView(AddChats(library: library, clusterID: library.store.clusters[index].id))
                size = NSSize(width: 440, height: 540)
            case "notch", "notch-popped", "notch-open", "notch-spread", "notch-drag", "notch-drop":
                // The notch beside a stand-in for Messages' window's edge, laid out as on screen.
                let window = CGRect(x: 320, y: 0, width: 400, height: 660), screen = CGRect(x: 0, y: 0, width: 720, height: 660)
                guard let tab = Notch.place(beside: window, screens: [screen], open: false),
                      let popped = Notch.place(beside: window, screens: [screen], open: false, popped: true),
                      let open = Notch.place(beside: window, screens: [screen], open: true) else { return 2 }
                let notch = NotchModel()
                let flip = { (r: CGRect) in CGRect(x: r.minX, y: screen.maxY - r.maxY, width: r.width, height: r.height) }
                notch.rects = NotchModel.Rects(tab: flip(tab), pop: flip(popped), open: flip(open))
                notch.isOpen = ["notch-open", "notch-spread", "notch-drag", "notch-drop"].contains(mode)
                notch.hovering = mode == "notch-popped"
                notch.near = true
                if ["notch-spread", "notch-drag", "notch-drop"].contains(mode) {
                    notch.expanded = library.store.clusters.last?.id
                }
                // "notch-drag": the first face picked up and held over the second, mid-way through rearranging;
                // "notch-drop": then let go, drawn just after it's put in its place.
                if mode == "notch-drag" || mode == "notch-drop" {
                    afterLayout = {
                        let faces = notch.rearrange.frames.compactMap { spot, frame -> CGRect? in
                            if case let .item(place, _) = spot, !place.subs { frame } else { nil }
                        }.sorted { ($0.minY, $0.minX) < ($1.minY, $1.minX) }
                        guard faces.count > 1 else { return }
                        let start = CGPoint(x: faces[0].midX, y: faces[0].midY)
                        notch.rearrange.moved(to: CGPoint(x: start.x + 6, y: start.y + 4), from: start)
                        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                        notch.rearrange.moved(to: CGPoint(x: faces[1].midX + 8, y: faces[1].midY + 6), from: start)
                        guard mode == "notch-drop" else { return }
                        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
                        notch.rearrange.ended(library: library)
                        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                        settle = 0.02
                    }
                }
                size = NSSize(width: screen.width, height: screen.height)
                root = AnyView(ZStack(alignment: .topLeading) {
                    LinearGradient(colors: [.indigo.opacity(0.55), .teal.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Rectangle().fill(NotchView.colour).frame(width: window.width).offset(x: window.minX)
                        .overlay(alignment: .topLeading) { Text("Messages").font(.system(size: 13, weight: .semibold)).padding(16).offset(x: window.minX) }
                    NotchView(notch: notch, model: model, library: library)
                })
            case let one where one.hasPrefix("chat:"):
                let index = Int(one.dropFirst(5)) ?? 0
                guard library.chats.indices.contains(index) else { return 2 }
                root = AnyView(ChatView(model: model, library: library, chatID: library.chats[index].id))
                size = NSSize(width: 480, height: 600)
            default:
                // "swiped": the first chat's row swiped open, its Remove button showing.
                if arguments.contains("swiped"), let first = library.store.clusters.first, let chat = first.chats.first {
                    Swipes.shared.open = first.id + "|" + chat
                }
                root = AnyView(RootView(model: model, library: library))
                // "narrow": as wide as Messages' list, where it opens over Messages.
                if arguments.contains("narrow") {
                    size = NSSize(width: SidebarDock.usual, height: 640)
                    model.docked = true
                }
            }
            let view = NSHostingView(rootView: root.frame(width: size.width, height: size.height).background(Theme.window))
            view.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -30000, y: -30000), size: size), styleMask: [.borderless],
                                  backing: .buffered, defer: false)
            window.contentView = view
            RunLoop.main.run(until: Date().addingTimeInterval(1))
            if let afterLayout {
                afterLayout()
                RunLoop.main.run(until: Date().addingTimeInterval(settle))
            }
            view.layoutSubtreeIfNeeded()
            view.display()
            guard let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return 1 }
            view.cacheDisplay(in: view.bounds, to: picture)
            guard let png = picture.representation(using: .png, properties: [:]), (try? png.write(to: URL(fileURLWithPath: file))) != nil else { return 1 }
            print("drew \(file)")
            return 0
        }
    }
}
