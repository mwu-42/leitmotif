import AppKit
import SwiftUI

/// `leitmotif __snapshot <file.png> [clusters|settings|add:<n>|chat:<n>|notch|notch-open] [dark] [contacts]`: draws the window (or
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
        let mode = arguments.dropFirst().first { !["dark", "contacts"].contains($0) } ?? "clusters"
        return MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            app.appearance = NSAppearance(named: arguments.contains("dark") ? .darkAqua : .aqua)
            let library = Library(runner: DryRun())
            library.refresh(force: true)
            RunLoop.main.run(until: Date().addingTimeInterval(1))
            if mode == "web" || mode == "web-chat" {
                return WebPicture.run(library: library, file: file, chat: mode == "web-chat", dark: arguments.contains("dark"))
            }
            let model = AppModel(library: library, contacts: arguments.contains("contacts") ? .notDetermined : .authorized)
            let root: AnyView
            var size = NSSize(width: 1100, height: 640)
            switch mode {
            case "settings":
                root = AnyView(SettingsView(model: model, library: library))
                size = NSSize(width: 460, height: 560)
            case let add where add.hasPrefix("add:"):
                let index = Int(add.dropFirst(4)) ?? 0
                guard library.store.clusters.indices.contains(index) else { return 2 }
                root = AnyView(AddChats(model: model, library: library, clusterID: library.store.clusters[index].id))
                size = NSSize(width: 440, height: 540)
            case "notch", "notch-open":
                // The notch on a stand-in for Messages' window's edge (its glass needs something behind it).
                let notch = NotchModel()
                notch.isOpen = mode == "notch-open"
                notch.flush = !arguments.contains("over")
                let tab = notch.isOpen ? Notch.open : Notch.tab
                size = NSSize(width: tab.width + 160, height: tab.height + 120)
                root = AnyView(HStack(spacing: 0) {
                    VStack { NotchView(notch: notch, model: model, library: library, glass: false).frame(width: tab.width, height: tab.height); Spacer() }
                        .padding(.top, 52)
                    Rectangle().fill(Color(nsColor: .windowBackgroundColor)).overlay(alignment: .topLeading) {
                        Text("Messages").font(.system(size: 13, weight: .semibold)).padding(16)
                    }
                }.background(LinearGradient(colors: [.indigo.opacity(0.55), .teal.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing)))
            case let one where one.hasPrefix("chat:"):
                let index = Int(one.dropFirst(5)) ?? 0
                guard library.chats.indices.contains(index) else { return 2 }
                root = AnyView(ChatView(model: model, library: library, chatID: library.chats[index].id))
                size = NSSize(width: 480, height: 600)
            default:
                root = AnyView(RootView(model: model, library: library))
            }
            let view = NSHostingView(rootView: root.frame(width: size.width, height: size.height).background(Theme.window))
            view.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -30000, y: -30000), size: size), styleMask: [.borderless],
                                  backing: .buffered, defer: false)
            window.contentView = view
            RunLoop.main.run(until: Date().addingTimeInterval(1))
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
