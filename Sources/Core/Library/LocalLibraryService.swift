import Foundation
import CryptoKit
import AVFoundation
import UIKit
import Observation

@MainActor
@Observable
public final class LocalLibraryService {
    public static let shared = LocalLibraryService()

    public var localItems: [MediaItem] = []
    public var subtitleItems: [MediaItem] = []
    public var isScanning = false
    public var lastError: String?

    private let thumbnailCacheDir: URL

    public init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        thumbnailCacheDir = caches.appendingPathComponent("DuoPlayerThumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: thumbnailCacheDir, withIntermediateDirectories: true)
        seedBundledDemoIfNeeded()
        refresh()
    }

    public var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    /// Stable, sandbox-UUID-independent key for a file inside Documents/.
    nonisolated public static func stableLocalID(for url: URL, relativeTo root: URL) -> String {
        let rootPath = root.standardizedFileURL.path
        let filePath = url.standardizedFileURL.path
        if filePath.hasPrefix(rootPath) {
            let rel = String(filePath.dropFirst(rootPath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return "local:\(rel)"
        }
        return "local:\(url.lastPathComponent)"
    }

    /// Deterministic SHA-256 disk cache key (replaces Swift's process-randomized hashValue).
    nonisolated private static func stableCacheKey(for string: String) -> String {
        let digest = SHA256.hash(data: Data(string.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    public var bundledDemoItem: MediaItem? {
        guard let mp4 = Bundle.main.url(forResource: "duo-demo", withExtension: "mp4", subdirectory: "Demo")
                ?? Bundle.main.url(forResource: "duo-demo", withExtension: "mp4") else {
            return nil
        }
        var subs: [String] = []
        if let srt = Bundle.main.url(forResource: "duo-demo", withExtension: "srt", subdirectory: "Demo")
            ?? Bundle.main.url(forResource: "duo-demo", withExtension: "srt") {
            subs.append(srt.path)
        }
        return MediaItem(
            id: "bundled:duo-demo",
            title: "DuoPlayer Cinema Demo",
            urlString: mp4.path,
            sourceKind: .bundledDemo,
            subtitlePaths: subs,
            groupTitle: "Demo",
            durationSeconds: 12.0
        )
    }

    public var sampleNetworkStreams: [MediaItem] {
        [
            MediaItem(
                id: "sample:apple-bipbop-hls",
                title: "Apple HLS BipBop (Multi-Track)",
                urlString: "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8",
                sourceKind: .networkURL,
                groupTitle: "HLS",
                durationSeconds: 600,
                isLiveStream: false
            ),
            MediaItem(
                id: "sample:apple-bipbop-basic",
                title: "Apple HLS Basic Stream",
                urlString: "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_4x3/bipbop_4x3_variant.m3u8",
                sourceKind: .networkURL,
                groupTitle: "HLS",
                durationSeconds: 1800,
                isLiveStream: false
            ),
            MediaItem(
                id: "sample:bbb-mp4",
                title: "Big Buck Bunny (HTTP MP4)",
                urlString: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/BigBuckBunny.mp4",
                sourceKind: .networkURL,
                groupTitle: "MP4",
                durationSeconds: 596,
                isLiveStream: false
            ),
        ]
    }

    private func seedBundledDemoIfNeeded() {
        let fm = FileManager.default
        let existing = (try? fm.contentsOfDirectory(atPath: documentsURL.path)) ?? []
        let hasMedia = existing.contains { MediaFileTypes.mediaExtensions.contains(URL(fileURLWithPath: $0).pathExtension.lowercased()) }
        guard !hasMedia else { return }

        if let mp4 = Bundle.main.url(forResource: "duo-demo", withExtension: "mp4", subdirectory: "Demo")
            ?? Bundle.main.url(forResource: "duo-demo", withExtension: "mp4") {
            let dest = documentsURL.appendingPathComponent("DuoPlayer Cinema Demo.mp4")
            if !fm.fileExists(atPath: dest.path) {
                try? fm.copyItem(at: mp4, to: dest)
            }
        }
        if let srt = Bundle.main.url(forResource: "duo-demo", withExtension: "srt", subdirectory: "Demo")
            ?? Bundle.main.url(forResource: "duo-demo", withExtension: "srt") {
            let dest = documentsURL.appendingPathComponent("DuoPlayer Cinema Demo.srt")
            if !fm.fileExists(atPath: dest.path) {
                try? fm.copyItem(at: srt, to: dest)
            }
        }
    }

    public func refresh() {
        isScanning = true
        lastError = nil
        let root = documentsURL

        Task.detached(priority: .userInitiated) {
            let (media, subs) = Self.scanDocuments(root: root)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.localItems = media
                self.subtitleItems = subs
                self.isScanning = false
            }
        }
    }

    nonisolated private static func scanDocuments(root: URL) -> ([MediaItem], [MediaItem]) {
        let fm = FileManager.default
        var media: [MediaItem] = []
        var subs: [MediaItem] = []

        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        if let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) {
            var allSubPathsByBase: [String: [String]] = [:]
            var pendingFiles: [(URL, Int64?, Date?)] = []

            for case let fileURL as URL in enumerator {
                let values = try? fileURL.resourceValues(forKeys: Set(keys))
                if values?.isDirectory == true { continue }
                let ext = fileURL.pathExtension.lowercased()
                let baseKey = fileURL.deletingPathExtension().path.lowercased()
                if MediaFileTypes.subtitleExtensions.contains(ext) {
                    allSubPathsByBase[baseKey, default: []].append(fileURL.path)
                    subs.append(
                        MediaItem(
                            id: "sub:\(Self.stableCacheKey(for: fileURL.lastPathComponent))",
                            title: fileURL.lastPathComponent,
                            urlString: fileURL.path,
                            sourceKind: .localFile,
                            fileSizeBytes: values?.fileSize.map(Int64.init),
                            modifiedAt: values?.contentModificationDate
                        )
                    )
                } else if MediaFileTypes.mediaExtensions.contains(ext) {
                    pendingFiles.append((fileURL, values?.fileSize.map(Int64.init), values?.contentModificationDate))
                }
            }

            for (url, size, modified) in pendingFiles {
                let baseKey = url.deletingPathExtension().path.lowercased()
                var matchedSubs = allSubPathsByBase[baseKey] ?? []
                let stem = url.deletingPathExtension().lastPathComponent.lowercased()
                let parentPath = url.deletingLastPathComponent().path.lowercased()
                for (subKey, paths) in allSubPathsByBase where subKey != baseKey {
                    let subURL = URL(fileURLWithPath: subKey)
                    if subURL.deletingLastPathComponent().path.lowercased() == parentPath &&
                        subURL.lastPathComponent.hasPrefix(stem + ".") {
                        matchedSubs.append(contentsOf: paths)
                    }
                }
                let uniqueSubs = Array(Set(matchedSubs)).sorted()
                media.append(
                    MediaItem(
                        id: Self.stableLocalID(for: url, relativeTo: root),
                        title: url.deletingPathExtension().lastPathComponent,
                        urlString: url.path,
                        sourceKind: .localFile,
                        subtitlePaths: uniqueSubs,
                        fileSizeBytes: size,
                        modifiedAt: modified
                    )
                )
            }
        }

        let sortedMedia = media.sorted { ($0.modifiedAt ?? .distantPast) > ($1.modifiedAt ?? .distantPast) }
        return (sortedMedia, subs)
    }

    @discardableResult
    public func importFile(from externalURL: URL) -> MediaItem? {
        let accessed = externalURL.startAccessingSecurityScopedResource()
        defer { if accessed { externalURL.stopAccessingSecurityScopedResource() } }

        let fm = FileManager.default
        let safeName = Self.sanitizedFilename(externalURL.lastPathComponent)
        let destURL = uniqueDestinationURL(for: safeName, in: documentsURL)
        do {
            try fm.copyItem(at: externalURL, to: destURL)
            let vals = try? destURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let item = MediaItem(
                id: Self.stableLocalID(for: destURL, relativeTo: documentsURL),
                title: destURL.deletingPathExtension().lastPathComponent,
                urlString: destURL.path,
                sourceKind: .localFile,
                fileSizeBytes: vals?.fileSize.map(Int64.init),
                modifiedAt: vals?.contentModificationDate
            )
            refresh()
            return item
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    public func uniqueDestinationURL(for rawName: String, in folder: URL) -> URL {
        let fm = FileManager.default
        let safe = Self.sanitizedFilename(rawName)
        let baseURL = URL(fileURLWithPath: safe)
        let stem = baseURL.deletingPathExtension().lastPathComponent
        let ext = baseURL.pathExtension
        var dest = folder.appendingPathComponent(safe)
        var counter = 1
        while fm.fileExists(atPath: dest.path) {
            let candidate = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
            dest = folder.appendingPathComponent(candidate)
            counter += 1
        }
        return dest
    }

    nonisolated public static func sanitizedFilename(_ raw: String) -> String {
        let stripped = URL(fileURLWithPath: raw.replacingOccurrences(of: "\\", with: "/")).lastPathComponent
        let cleaned = stripped
            .replacingOccurrences(of: "\0", with: "")
            .replacingOccurrences(of: "..", with: "_")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        if cleaned.isEmpty { return "media-\(Int(Date().timeIntervalSince1970)).mp4" }
        return String(cleaned.prefix(160))
    }

    public func renameItem(_ item: MediaItem, to newName: String) {
        let trimmed = Self.sanitizedFilename(newName)
        guard !trimmed.isEmpty, item.sourceKind == .localFile else { return }
        let oldURL = URL(fileURLWithPath: item.urlString)
        let ext = oldURL.pathExtension
        let safeName = ext.isEmpty || trimmed.lowercased().hasSuffix(".\(ext.lowercased())") ? trimmed : "\(trimmed).\(ext)"
        let newURL = oldURL.deletingLastPathComponent().appendingPathComponent(safeName)
        do {
            try FileManager.default.moveItem(at: oldURL, to: newURL)
            refresh()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func deleteItem(_ item: MediaItem) {
        guard item.sourceKind == .localFile else { return }
        let fm = FileManager.default
        do {
            try fm.removeItem(atPath: item.urlString)
            // Remove matched sidecar subtitle files cleanly only if no other local item references them
            for sub in item.subtitlePaths {
                let sharedWithOther = localItems.contains { $0.id != item.id && $0.subtitlePaths.contains(sub) }
                if !sharedWithOther {
                    try? fm.removeItem(atPath: sub)
                }
            }
            // Remove stale references from progress/favorites/playlists
            let store = AppDataStore.shared
            store.progressByID.removeValue(forKey: item.id)
            store.favorites.removeAll { $0.id == item.id }
            for i in store.playlists.indices {
                store.playlists[i].items.removeAll { $0.id == item.id }
            }
            store.saveNow()
            // Remove cached thumbnail
            let key = Self.stableCacheKey(for: item.id)
            try? fm.removeItem(at: thumbnailCacheDir.appendingPathComponent("\(key).jpg"))
            refresh()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func cachedThumbnail(for item: MediaItem) -> UIImage? {
        guard item.sourceKind == .localFile || item.sourceKind == .bundledDemo else { return nil }
        let key = Self.stableCacheKey(for: item.id)
        let thumbURL = thumbnailCacheDir.appendingPathComponent("\(key).jpg")
        if let data = try? Data(contentsOf: thumbURL), let img = UIImage(data: data) {
            return img
        }
        return nil
    }

    public func generateThumbnailIfNeeded(for item: MediaItem) async -> UIImage? {
        if let cached = cachedThumbnail(for: item) { return cached }
        guard item.sourceKind == .localFile || item.sourceKind == .bundledDemo,
              let url = item.url else { return nil }
        let key = Self.stableCacheKey(for: item.id)
        let thumbURL = thumbnailCacheDir.appendingPathComponent("\(key).jpg")

        return await Task.detached(priority: .utility) { () -> UIImage? in
            let asset = AVURLAsset(url: url)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 480, height: 270)
            let time = CMTime(seconds: 1.5, preferredTimescale: 600)
            guard let cg = try? gen.copyCGImage(at: time, actualTime: nil) else { return nil }
            let image = UIImage(cgImage: cg)
            if let jpeg = image.jpegData(compressionQuality: 0.72) {
                try? jpeg.write(to: thumbURL, options: [.atomic])
            }
            return image
        }.value
    }

    public func clearThumbnailCache() {
        try? FileManager.default.removeItem(at: thumbnailCacheDir)
        try? FileManager.default.createDirectory(at: thumbnailCacheDir, withIntermediateDirectories: true)
    }
}
