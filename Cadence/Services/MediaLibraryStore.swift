import Foundation
import SwiftUI

@MainActor
final class MediaLibraryStore: ObservableObject {
    static let shared = MediaLibraryStore()

    @AppStorage("completedMediaIDs") private var completedRaw = ""
    @AppStorage("favoritedMediaIDs") private var favoritedRaw = ""
    @AppStorage("downloadedMediaIDs") private var downloadedRaw = ""
    /// Opened items, oldest first. Feed items age out in days, so only recent reads matter.
    @AppStorage("readMediaIDs") private var readRaw = ""
    private let readLimit = 500

    private init() {}

    func isRead(_ item: MediaItem) -> Bool {
        idSet(from: readRaw).contains(item.id.uuidString)
    }

    func markRead(_ item: MediaItem) {
        let id = item.id.uuidString
        var ids = readRaw.split(separator: ",").map(String.init).filter { !$0.isEmpty && $0 != id }
        ids.append(id)
        readRaw = ids.suffix(readLimit).joined(separator: ",")
        objectWillChange.send()
    }

    func isCompleted(_ item: MediaItem) -> Bool {
        idSet(from: completedRaw).contains(item.id.uuidString)
    }

    func isFavorited(_ item: MediaItem) -> Bool {
        idSet(from: favoritedRaw).contains(item.id.uuidString)
    }

    func isDownloaded(_ item: MediaItem) -> Bool {
        idSet(from: downloadedRaw).contains(item.id.uuidString)
    }

    func toggleCompleted(_ item: MediaItem) {
        toggle(item.id.uuidString, storage: &completedRaw)
    }

    func toggleFavorited(_ item: MediaItem) {
        toggle(item.id.uuidString, storage: &favoritedRaw)
    }

    func toggleDownloaded(_ item: MediaItem) {
        toggle(item.id.uuidString, storage: &downloadedRaw)
    }

    private func toggle(_ id: String, storage: inout String) {
        var set = idSet(from: storage)
        if set.contains(id) {
            set.remove(id)
        } else {
            set.insert(id)
        }
        storage = set.sorted().joined(separator: ",")
        objectWillChange.send()
    }

    private func idSet(from raw: String) -> Set<String> {
        Set(raw.split(separator: ",").map(String.init).filter { !$0.isEmpty })
    }
}