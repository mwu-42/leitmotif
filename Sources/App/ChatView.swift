import AppKit
import SwiftUI

/// Replying from leitmotif: a chat's latest messages, and a box to send text and files from. It goes
/// through Messages itself (the first time, macOS asks whether leitmotif may control Messages).
struct ChatView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: Library
    let chatID: String
    @Local private var messages: [MessageItem] = []
    @Local private var more = false
    @Local private var cursor: String?
    @Local private var generation = 0
    @Local private var loadingEarlier = false
    @Local private var draft = ""
    @Local private var files: [URL] = []
    @Local private var sending = false
    @Local private var problem: String?
    @Local private var loaded: Date??
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss

    var chat: Chat? { library.chat(chatID) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(chat?.name ?? "Chat").font(.headline).lineLimit(1)
                Spacer()
                if let chat { Button("Open in Messages") { model.open(chat) } }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(14)
            Divider()
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        if more {
                            Button("Earlier messages") { Task { await load(earlier: true) } }
                                .buttonStyle(.borderless).frame(maxWidth: .infinity).padding(.bottom, 6)
                        }
                        ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                            let previous = index > 0 ? messages[index - 1] : nil
                            if previous.map({ message.date - $0.date > 3_600_000 }) ?? true {
                                Text(Date(timeIntervalSince1970: Double(message.date) / 1000).formatted(date: .abbreviated, time: .shortened))
                                    .font(.system(size: 10)).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 8)
                            }
                            if chat?.isGroup == true, !message.fromMe, let sender = message.sender,
                               previous?.sender != sender || previous?.fromMe == true {
                                Text(sender).font(.system(size: 10)).foregroundStyle(.secondary).padding(.leading, 10).padding(.top, 4)
                            }
                            Bubble(message: message).id(message.id)
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(12)
                }
                .onChange(of: messages.last?.id) { _, _ in scroller.scrollTo("end", anchor: .bottom) }
            }
            Divider()
            if !files.isEmpty {
                HStack {
                    Text("📎 " + files.map(\.lastPathComponent).joined(separator: ", ")).font(.system(size: 11)).lineLimit(1)
                    Spacer()
                    Button("Remove") { files = [] }.buttonStyle(.borderless).font(.system(size: 11))
                }
                .padding(.horizontal, 12).padding(.top, 8)
            }
            if let problem {
                Text("Not sent: " + problem).font(.system(size: 11)).foregroundStyle(.orange).padding(.horizontal, 12).padding(.top, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(alignment: .bottom, spacing: 8) {
                Button { attach() } label: { Image(systemName: "paperclip") }
                    .buttonStyle(.borderless).help("Attach files").accessibilityLabel("Attach files")
                TextField("iMessage", text: $draft, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...6)
                    .focused($typing)
                    .onSubmit(send)
                Button("Send", action: send)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(sending || (draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && files.isEmpty) || chat == nil)
            }
            .padding(12)
        }
        .frame(width: 480, height: 600)
        .task { await load(earlier: false) }
        .onChange(of: chat?.changed) { _, _ in Task { await load(earlier: false) } }
        .onAppear { typing = true }
    }

    /// The newest page, merged with what's loaded (earlier pages kept); or, `earlier`, the page before.
    /// A load overtaken by a newer one is dropped.
    private func load(earlier: Bool) async {
        guard let chat else { return }
        if earlier {
            guard !loadingEarlier, more, let cursor else { return }
            loadingEarlier = true
            defer { loadingEarlier = false }
            let mine = generation
            guard let page = await library.messages(of: chat, before: cursor), mine == generation else { return }
            let known = Set(messages.map(\.id))
            messages = page.messages.filter { !known.contains($0.id) } + messages
            more = page.more
            self.cursor = page.cursor
            return
        }
        generation += 1
        let mine = generation
        guard let page = await library.messages(of: chat, before: nil), mine == generation else { return }
        if let first = page.messages.first, messages.contains(where: { $0.id == first.id }) {
            // Older ones already loaded are kept, and the paging cursor with them.
            let newer = Set(page.messages.map(\.id))
            messages = messages.filter { !newer.contains($0.id) && ($0.date, $0.id) < (first.date, first.id) } + page.messages
        } else {
            messages = page.messages
            more = page.more
            cursor = page.cursor
        }
    }

    private func attach() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Choose files to send"
        if panel.runModal() == .OK { files += panel.urls }
    }

    private func send() {
        guard let chat, !sending else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let attached = files
        guard !text.isEmpty || !attached.isEmpty else { return }
        sending = true
        problem = nil
        Task {
            var failed: SendError?
            for file in attached {
                if let error = await library.send(copyOf: file, to: chat) { failed = error; break }
                // Sent: off the list, so trying again never sends it twice.
                if let index = files.firstIndex(of: file) { files.remove(at: index) }
            }
            if failed == nil, !text.isEmpty {
                failed = await library.send(text: text, to: chat)
                // What was typed meanwhile stays.
                if failed == nil, draft.trimmingCharacters(in: .whitespacesAndNewlines) == text { draft = "" }
            }
            sending = false
            if let failed { problem = failed.description }
            await load(earlier: false)
        }
    }
}

struct Bubble: View {
    let message: MessageItem

    var body: some View {
        VStack(alignment: message.fromMe ? .trailing : .leading, spacing: 2) {
            ForEach(message.attachments, id: \.id) { attachment in
                Label(attachment.name, systemImage: attachment.kind == "image" ? "photo" : attachment.kind == "video" ? "film"
                      : attachment.kind == "audio" ? "waveform" : "paperclip")
                    .font(.system(size: 12))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
            }
            if !message.text.isEmpty {
                Text(message.text)
                    .font(.system(size: 13))
                    .textSelection(.enabled)
                    .foregroundStyle(message.fromMe ? .white : .primary)
                    .padding(.horizontal, 11).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 16).fill(message.fromMe ? Color.accentColor : Color.primary.opacity(0.08)))
            }
        }
        .frame(maxWidth: 340, alignment: message.fromMe ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: message.fromMe ? .trailing : .leading)
    }
}
