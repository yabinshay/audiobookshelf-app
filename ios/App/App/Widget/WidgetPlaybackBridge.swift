import Foundation
import UIKit
import WidgetKit
import RealmSwift

private struct WidgetBookmark: Codable {
    var sessionID: String
    var serverID: String?
    var userID: String?
    var itemID: String
    var episodeID: String?
    var localID: String?
}

// All writes to the small shared snapshot run on the main queue.
// The extension never gets server credentials or a Realm connection.
enum WidgetPlaybackBridge {
    private static let bookmarkKey = "ABSWidgetResumeBookmark.v1"
    private static var snapshot: WidgetSnapshot?
    private static var activeID: String?
    private static var resuming = false
    static let resumed = Notification.Name("ABSWidgetResumed")

    private static var bookmark: WidgetBookmark? {
        get {
            guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
            return try? JSONDecoder().decode(WidgetBookmark.self, from: data)
        }
        set {
            UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: bookmarkKey)
        }
    }

    static func begin(_ session: PlaybackSession) {
        guard let itemID = session.libraryItemId else { return }
        let mark = WidgetBookmark(sessionID: session.id, serverID: session.serverConnectionConfigId,
            userID: session.userId ?? Store.serverConfig?.userId, itemID: itemID, episodeID: session.episodeId,
            localID: session.localLibraryItem?.id)
        let settings = Database.shared.getDeviceSettings()
        let value = WidgetSnapshot(sessionID: session.id, title: session.displayTitle ?? "Audiobookshelf",
            author: session.displayAuthor ?? "", duration: finite(session.duration), position: finite(session.currentTime),
            playing: false, updatedAt: Date(), cover: nil, backward: settings.jumpBackwardsTime,
            forward: settings.jumpForwardTime, notice: nil)
        DispatchQueue.main.async {
            var next = value
            // Keep the last cover for the same book/account while a new session fetches it.
            if let previous = bookmark, previous.serverID == mark.serverID,
               previous.userID == mark.userID, previous.itemID == mark.itemID,
               previous.episodeID == mark.episodeID,
               let cached = snapshot ?? WidgetSnapshotStore.load(),
               cached.sessionID == previous.sessionID {
                next.cover = cached.cover
            }
            activeID = mark.sessionID
            bookmark = mark
            snapshot = next
            publish()
        }
    }

    static func update(sessionID: String, position: Double, duration: Double, playing: Bool) {
        guard position.isFinite, duration.isFinite else { return }
        DispatchQueue.main.async {
            guard activeID == sessionID, var value = snapshot else { return }
            let now = Date()
            let timeSinceUpdate = now.timeIntervalSince(value.updatedAt)
            let stateChanged = value.playing != playing
            let seeked = abs(value.position - position) > max(5, timeSinceUpdate * 4)
            guard stateChanged || seeked || timeSinceUpdate >= 15 || value.notice != nil else { return }
            value.position = min(max(0, position), max(0, duration))
            value.duration = max(0, duration)
            value.playing = playing
            value.updatedAt = now
            value.notice = nil
            snapshot = value
            publish()
        }
    }

    static func setCover(sessionID: String, image: UIImage) {
        // Downsample once; the widget does not download images or need auth.
        let scale = min(1, 512 / max(1, max(image.size.width, image.size.height)))
        let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let thumbnail = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.jpegData(compressionQuality: 0.75)
        DispatchQueue.main.async {
            guard activeID == sessionID, var value = snapshot else { return }
            value.cover = thumbnail
            snapshot = value
            publish()
        }
    }

    static func stopped() {
        DispatchQueue.main.async {
            activeID = nil
            guard var value = snapshot ?? WidgetSnapshotStore.load() else { return }
            value.playing = false
            value.updatedAt = Date()
            snapshot = value
            publish()
        }
    }

    static func validateAccount() {
        DispatchQueue.main.async {
            guard let mark = bookmark else { return }
            let config = Store.serverConfig
            if mark.serverID != config?.id || mark.userID != config?.userId {
                activeID = nil
                bookmark = nil
                snapshot = nil
                WidgetSnapshotStore.clear()
                WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.kind)
            }
        }
    }

    private static func finite(_ number: Double) -> Double {
        number.isFinite ? max(0, number) : 0
    }

    private static func publish() {
        if let value = snapshot, WidgetSnapshotStore.save(value) {
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.kind)
        }
    }

    private static func showNotice(_ message: String) {
        guard var value = snapshot ?? WidgetSnapshotStore.load() else { return }
        value.notice = message
        value.playing = false
        snapshot = value
        publish()
    }

    @available(iOS 17.0, *)
    @MainActor static func perform(sessionID: String, command: WidgetCommand) async {
        guard !resuming else { return }
        guard let mark = bookmark, mark.sessionID == sessionID else { return }
        let config = Store.serverConfig
        guard config?.id == mark.serverID, config?.userId == mark.userID else {
            validateAccount()
            return
        }

        if let live = PlayerHandler.getPlaybackSession() {
            guard live.id == sessionID else { return } // stale widget may not control a different book
            let settings = Database.shared.getDeviceSettings()
            switch command {
            case .toggle: PlayerHandler.paused = !PlayerHandler.paused
            case .backward: PlayerHandler.seekBackward(amount: Double(settings.jumpBackwardsTime))
            case .forward: PlayerHandler.seekForward(amount: Double(settings.jumpForwardTime))
            }
            return
        }

        guard command == .toggle else { showNotice("先开始播放"); return }
        resuming = true
        defer { resuming = false }
        let restored: PlaybackSession?
        if let localID = mark.localID {
            // Load the latest local database position, not the cached widget position.
            guard let item = Database.shared.getLocalLibraryItem(localLibraryItemId: localID),
                  !item.isInvalid, item.serverConnectionConfigId == mark.serverID else {
                showNotice("下载已不可用"); return
            }
            // Avoid a podcast episode-ID mismatch in the current native local session model.
            guard item.isBook else { showNotice("请在 App 中恢复此播客"); return }
            if Connectivity.isConnectedToInternet, mark.serverID != nil,
               let remote = await ApiClient.getMediaProgress(libraryItemId: mark.itemID, episodeId: nil) {
                guard let local = Database.shared.getLocalMediaProgress(localMediaProgressId: localID) else {
                    showNotice("请在 App 中同步进度"); return
                }
                if remote.lastUpdate > local.lastUpdate {
                    do { try local.updateFromServerMediaProgress(remote) }
                    catch { showNotice("无法同步进度"); return }
                }
            }
            guard let currentItem = Database.shared.getLocalLibraryItem(localLibraryItemId: localID),
                  !currentItem.isInvalid else { showNotice("下载已不可用"); return }
            restored = currentItem.getPlaybackSession(episode: nil)
        } else {
            guard config != nil else { showNotice("请先连接服务器"); return }
            // Ask the server for a new playback session, using its latest progress.
            restored = await withCheckedContinuation { continuation in
                ApiClient.startPlaybackSession(libraryItemId: mark.itemID, episodeId: mark.episodeID, forceTranscode: false) { session in
                    continuation.resume(returning: session.id.isEmpty ? nil : session)
                }
            }
        }
        guard let restored = restored, PlayerHandler.getPlaybackSession() == nil,
              bookmark?.sessionID == sessionID, Store.serverConfig?.id == mark.serverID,
              Store.serverConfig?.userId == mark.userID else { showNotice("无法恢复播放"); return }
        let session = restored
        guard session.libraryItemId == mark.itemID, !session.audioTracks.isEmpty,
              session.duration > 0, session.currentTime.isFinite,
              session.currentTime < session.duration else { showNotice("请在 App 中选择播放"); return }
        do {
            try session.save()
            PlayerHandler.startPlayback(sessionId: session.id, playWhenReady: true, playbackRate: PlayerSettings.main().playbackRate)
            NotificationCenter.default.post(name: resumed, object: nil)
        } catch {
            showNotice("恢复失败，请打开 App")
        }
    }
}
