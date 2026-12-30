import Foundation

// The extension only reads this small, credential-free snapshot.
// The actual playback database and resume bookmark stay in the app sandbox.
struct WidgetSnapshot: Codable {
    static let kind = "ABSContinueListening"
    var sessionID: String
    var title: String
    var author: String
    var duration: Double
    var position: Double
    var playing: Bool
    var updatedAt: Date
    var cover: Data?
    var backward: Int
    var forward: Int
    var notice: String?

    var progress: Double {
        guard duration.isFinite, duration > 0, position.isFinite else { return 0 }
        return min(1, max(0, position / duration))
    }
    var remainingMinutes: Int {
        guard duration.isFinite, position.isFinite else { return 0 }
        return Int(min(1_000_000, max(0, ceil((duration - position) / 60))))
    }
    func isPlaying(at date: Date) -> Bool {
        playing && date.timeIntervalSince(updatedAt) < 60
    }
    static let preview = WidgetSnapshot(sessionID: "preview", title: "继续收听", author: "Audiobookshelf",
        duration: 3600, position: 1800, playing: false, updatedAt: Date(), cover: nil, backward: 15, forward: 30, notice: nil)
}

enum WidgetSnapshotStore {
    private static var url: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "ABSWidgetGroup") as? String,
              group.hasPrefix("group.") else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("abs-widget-v1.json")
    }
    static func load() -> WidgetSnapshot? {
        guard let url = url, let data = try? Data(contentsOf: url), data.count < 1_000_000 else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }
    @discardableResult
    static func save(_ snapshot: WidgetSnapshot) -> Bool {
        guard let url = url, let data = try? JSONEncoder().encode(snapshot) else { return false }
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch { return false }
    }
    static func clear() {
        if let url = url { try? FileManager.default.removeItem(at: url) }
    }
}
