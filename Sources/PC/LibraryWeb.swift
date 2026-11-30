import Foundation

/// The library, as the PC page sees it (left out of a build made `--without pc`).
extension Library: WebBackend {
    /// A chat in one of the clusters (only those are reachable from the PC).
    func clusterChat(_ id: String) -> Chat? { isOnACluster(id) ? chat(id) : nil }

    func attachment(_ id: Int64, range: String?) async -> WebResponse {
        let reader = self.reader
        let allowed = Set(store.clusters.flatMap(\.allChats).compactMap { chat($0) }.flatMap(\.rowids))
        let convert = audioConverter
        return await Task.detached { () -> WebResponse in
            guard let file = try? reader.attachment(id) else { return .text(404, "No such attachment") }
            guard !file.chats.isDisjoint(with: allowed) else { return .text(404, "No such attachment") }
            return Attachments.response(for: file, range: range, audio: convert)
        }.value
    }
}
