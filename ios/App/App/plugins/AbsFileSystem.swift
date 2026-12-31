//
//  AbsFileSystem.swift
//  App
//
//  Created by advplyr on 5/13/22.
//

import Foundation
import Capacitor
import CryptoKit
import ImageIO
import UIKit

@objc(AbsFileSystem)
public class AbsFileSystem: CAPPlugin, CAPBridgedPlugin {
    public var identifier = "AbsFileSystemPlugin"
    public var jsName = "AbsFileSystem"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "selectFolder", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "checkFolderPermission", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "scanFolder", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "removeFolder", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "removeLocalLibraryItem", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "scanLocalLibraryItem", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "deleteItem", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "deleteTrackFromItem", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "readUICache", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "writeUICache", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "cachedCover", returnType: CAPPluginReturnPromise)
    ]
    
    @objc func selectFolder(_ call: CAPPluginCall) {
        let mediaType = call.getString("mediaType")

        AbsLogger.info(message: "Select Folder for media type \(mediaType ?? "UNSET")")
        
        call.unavailable("Not available on iOS")
    }
    
    @objc func checkFolderPermission(_ call: CAPPluginCall) {
        let folderUrl = call.getString("folderUrl")

        AbsLogger.info(message: "checkFolderPermission for folder \(folderUrl ?? "UNSET")")
        
        call.unavailable("Not available on iOS")
    }
    
    @objc func scanFolder(_ call: CAPPluginCall) {
        let folderId = call.getString("folderId")
        let forceAudioProbe = call.getBool("forceAudioProbe", false)

        AbsLogger.info(message: "scanFolder \(folderId ?? "UNSET") | Force Probe = \(forceAudioProbe)")
        
        call.unavailable("Not available on iOS")
    }

    @objc func removeFolder(_ call: CAPPluginCall) {
        let folderId = call.getString("folderId")

        AbsLogger.info(message: "removeFolder \(folderId ?? "UNSET")")
        
        call.unavailable("Not available on iOS")
    }
    
    @objc func removeLocalLibraryItem(_ call: CAPPluginCall) {
        let localLibraryItemId = call.getString("localLibraryItemId")

        AbsLogger.info(message: "removeLocalLibraryItem \(localLibraryItemId ?? "UNSET")")
        
        call.unavailable("Not available on iOS")
    }
    
    @objc func scanLocalLibraryItem(_ call: CAPPluginCall) {
        let localLibraryItemId = call.getString("localLibraryItemId")
        let forceAudioProbe = call.getBool("forceAudioProbe", false)

        AbsLogger.info(message: "scanLocalLibraryItem \(localLibraryItemId ?? "UNSET") | Force Probe = \(forceAudioProbe)")
        
        call.unavailable("Not available on iOS")
    }
    
    @objc func deleteItem(_ call: CAPPluginCall) {
        let localLibraryItemId = call.getString("id")
        let contentUrl = call.getString("contentUrl")
        
        AbsLogger.info(message: "deleteItem \(localLibraryItemId ?? "UNSET") url \(contentUrl ?? "UNSET")")
        
        var success = false
        do {
            if let localLibraryItemId = localLibraryItemId, let item = Database.shared.getLocalLibraryItem(localLibraryItemId: localLibraryItemId) {
                try FileManager.default.removeItem(at: item.contentDirectory!)
                try item.delete()
                success = true
            }
        } catch {
            AbsLogger.error(message: "Failed to delete \(error)")
            success = false
        }
        
        call.resolve(["success": success])
    }
    
    @objc func deleteTrackFromItem(_ call: CAPPluginCall) {
        let localLibraryItemId = call.getString("id")
        let trackLocalFileId = call.getString("trackLocalFileId")

        AbsLogger.info(message: "deleteTrackFromItem \(localLibraryItemId ?? "UNSET") track file \(trackLocalFileId ?? "UNSET")")
        
        var success = false
        if let localLibraryItemId = localLibraryItemId, let trackLocalFileId = trackLocalFileId, let item = Database.shared.getLocalLibraryItem(localLibraryItemId: localLibraryItemId) {
            do {
                try item.update {
                    do {
                        if let fileIndex = item.localFiles.firstIndex(where: { $0.id == trackLocalFileId }) {
                            try FileManager.default.removeItem(at: item.localFiles[fileIndex].contentPath)
                            item.realm?.delete(item.localFiles[fileIndex])
                            if item.isPodcast, let media = item.media {
                                if let episodeIndex = media.episodes.firstIndex(where: { $0.audioTrack?.localFileId == trackLocalFileId }) {
                                    media.episodes.remove(at: episodeIndex)
                                }
                                item.media = media
                            }
                            call.resolve(try item.asDictionary())
                            success = true
                        }
                    } catch {
                        AbsLogger.error(message: "Failed to delete \(error)")
                        success = false
                    }
                }
            } catch {
                AbsLogger.error(message: "Failed to delete \(error)")
                success = false
            }
        }
        
        if !success {
            call.resolve(["success": success])
        }
    }

    // App sandbox only; never store credentials, audio files or shared widget data here.
    private static let uiCacheQueue = DispatchQueue(label: "abs.ui-cache")
    private static let uiCacheLimit = 500_000_000
    private static let cacheKeys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]

    private static func cacheURL(key: String, kind: String) throws -> URL {
        let fm = FileManager.default
        let directory = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("ABSUI-v5", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(hash + "." + kind)
    }

    private static func touch(_ url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    // All reads, writes and evictions share the single queue.
    private static func reserve(_ bytes: Int, at url: URL) -> Bool {
        let fm = FileManager.default
        guard bytes <= uiCacheLimit,
              let urls = try? fm.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: Array(cacheKeys)) else { return false }
        var entries: [(URL, Int, Date)] = []
        var total = bytes
        for item in urls where item != url {
            guard let values = try? item.resourceValues(forKeys: cacheKeys), values.isRegularFile == true,
                  let size = values.fileSize else { continue }
            entries.append((item, size, values.contentModificationDate ?? .distantPast))
            total += size
        }
        for entry in entries.sorted(by: { $0.2 < $1.2 }) where total > uiCacheLimit {
            do { try fm.removeItem(at: entry.0); total -= entry.1 } catch {}
        }
        return total <= uiCacheLimit
    }

    @objc func readUICache(_ call: CAPPluginCall) {
        guard let key = call.getString("key"), key.count <= 4096 else { call.resolve(); return }
        Self.uiCacheQueue.async {
            guard let url = try? Self.cacheURL(key: key, kind: "json"),
                  let data = try? Data(contentsOf: url), data.count <= 2_000_000,
                  let value = String(data: data, encoding: .utf8) else { call.resolve(); return }
            Self.touch(url)
            call.resolve(["value": value])
        }
    }

    @objc func writeUICache(_ call: CAPPluginCall) {
        guard let key = call.getString("key"), key.count <= 4096,
              let value = call.getString("value"), let data = value.data(using: .utf8),
              data.count <= 2_000_000 else { call.resolve(); return }
        Self.uiCacheQueue.async {
            do {
                let url = try Self.cacheURL(key: key, kind: "json")
                guard Self.reserve(data.count, at: url) else { call.resolve(); return }
                try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                Self.touch(url)
                call.resolve(["saved": true])
            } catch { call.resolve() }
        }
    }

    @objc func cachedCover(_ call: CAPPluginCall) {
        guard let key = call.getString("key"), key.count <= 4096 else { call.resolve(); return }
        let remote = call.getString("url")
        Self.uiCacheQueue.async {
            guard let destination = try? Self.cacheURL(key: key, kind: "jpg") else { call.resolve(); return }
            if FileManager.default.fileExists(atPath: destination.path) {
                Self.touch(destination)
                call.resolve(["path": destination.absoluteString])
                return
            }
            guard let remote = remote, let url = URL(string: remote),
                  ["https", "http"].contains(url.scheme ?? "") else { call.resolve(); return }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
            request.httpMethod = "GET"
            URLSession.shared.downloadTask(with: request) { temporary, response, error in
                guard error == nil, let temp = temporary,
                      let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                      let size = try? temp.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 20_000_000,
                      let source = CGImageSourceCreateWithURL(temp as CFURL, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 640
                      ] as CFDictionary),
                      let bytes = UIImage(cgImage: image).jpegData(compressionQuality: 0.85) else { call.resolve(); return }
                Self.uiCacheQueue.async {
                    do {
                        guard Self.reserve(bytes.count, at: destination) else { call.resolve(); return }
                        try bytes.write(to: destination, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                        Self.touch(destination)
                        call.resolve(["path": destination.absoluteString])
                    } catch { call.resolve() }
                }
            }.resume()
        }
    }
}
