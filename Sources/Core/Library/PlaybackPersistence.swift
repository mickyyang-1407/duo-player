import Foundation
import Observation

public struct PlayerSettings: Codable, Equatable, Sendable {
    public var networkCachingMs: Int = 1500
    public var hardwareDecoding: Bool = true
    public var backgroundAudioEnabled: Bool = true
    public var seekStepSeconds: Int = 10
    public var autoLoadMatchingSubtitle: Bool = true
    public var preferredSubtitleScale: Float = 1.0
    public var gestureSwipeEnabled: Bool = true
    public var rememberPlaybackPosition: Bool = true
    public var defaultPlaybackRate: Float = 1.0
    public var preferredLanguage: String = "system" // "system", "zh-Hant", "en"

    public init() {}
}

public struct StoredStateSnapshot: Codable {
    public var progressByID: [String: WatchProgress] = [:]
    public var recentURLs: [MediaItem] = []
    public var favorites: [MediaItem] = []
    public var servers: [NetworkServerProfile] = []
    public var iptvSources: [IPTVPlaylistSource] = []
    public var playlists: [UserPlaylist] = []
    public var settings: PlayerSettings = PlayerSettings()
}

/// Persists non-secret app library state (progress, history, servers without passwords, playlists, settings) to Application Support.
@MainActor
@Observable
public final class AppDataStore {
    public static let shared = AppDataStore()

    public var progressByID: [String: WatchProgress] = [:]
    public var recentURLs: [MediaItem] = []
    public var favorites: [MediaItem] = []
    public var servers: [NetworkServerProfile] = []
    public var iptvSources: [IPTVPlaylistSource] = []
    public var playlists: [UserPlaylist] = []
    public var settings: PlayerSettings = PlayerSettings()

    private let storeURL: URL
    private var saveWorkItem: DispatchWorkItem?

    public init(storeURL: URL? = nil) {
        if let storeURL {
            self.storeURL = storeURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            let dir = appSupport.appendingPathComponent("DuoPlayer", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.storeURL = dir.appendingPathComponent("state.json")
        }
        load()
    }

    public func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let snap = try? JSONDecoder().decode(StoredStateSnapshot.self, from: data) else {
            return
        }
        progressByID = snap.progressByID
        recentURLs = snap.recentURLs
        favorites = snap.favorites
        servers = snap.servers
        iptvSources = snap.iptvSources
        playlists = snap.playlists
        settings = snap.settings
    }

    public func scheduleSave() {
        saveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.saveNow()
            }
        }
        saveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    public func saveNow() {
        let snap = StoredStateSnapshot(
            progressByID: progressByID,
            recentURLs: recentURLs,
            favorites: favorites,
            servers: servers,
            iptvSources: iptvSources,
            playlists: playlists,
            settings: settings
        )
        guard let data = try? JSONEncoder().encode(snap) else { return }
        try? data.write(to: storeURL, options: [.atomic])
    }

    public func updateProgress(for item: MediaItem, position: Double, duration: Double) {
        guard settings.rememberPlaybackPosition, !item.isLiveStream, position.isFinite, duration.isFinite, duration > 3 else { return }
        let clampedPos = max(0, min(duration, position))
        // If essentially finished (>= 97%), clear resume marker so replay starts cleanly.
        if clampedPos / duration >= 0.97 {
            progressByID.removeValue(forKey: item.id)
        } else if clampedPos >= 1 {
            progressByID[item.id] = WatchProgress(
                mediaID: item.id,
                title: item.title,
                urlString: item.urlString,
                sourceKind: item.sourceKind,
                positionSeconds: clampedPos,
                durationSeconds: duration,
                updatedAt: Date(),
                serverCredentialID: item.serverCredentialID,
                customUserAgent: item.customUserAgent,
                customReferer: item.customReferer
            )
        }
        scheduleSave()
    }

    public var continueWatching: [WatchProgress] {
        progressByID.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func recordRecentURL(_ item: MediaItem) {
        guard item.sourceKind == .networkURL || item.sourceKind == .iptvChannel else { return }
        recentURLs.removeAll { $0.urlString == item.urlString }
        recentURLs.insert(item, at: 0)
        if recentURLs.count > 30 {
            recentURLs = Array(recentURLs.prefix(30))
        }
        scheduleSave()
    }

    public func toggleFavorite(_ item: MediaItem) {
        if let idx = favorites.firstIndex(where: { $0.id == item.id }) {
            favorites.remove(at: idx)
        } else {
            favorites.insert(item, at: 0)
        }
        scheduleSave()
    }

    public func isFavorite(_ item: MediaItem) -> Bool {
        favorites.contains { $0.id == item.id }
    }

    public func addOrUpdateServer(_ server: NetworkServerProfile, password: String?) {
        if let password {
            let stored = KeychainCredentialStore.shared.saveSecret(password, forKey: "server:\(server.id)")
            var updated = server
            updated.hasStoredPassword = !password.isEmpty && stored
            upsertServer(updated)
        } else {
            upsertServer(server)
        }
    }

    private func upsertServer(_ server: NetworkServerProfile) {
        if let idx = servers.firstIndex(where: { $0.id == server.id }) {
            servers[idx] = server
        } else {
            servers.insert(server, at: 0)
        }
        saveNow()
    }

    public func deleteServer(_ server: NetworkServerProfile) {
        KeychainCredentialStore.shared.deleteSecret(forKey: "server:\(server.id)")
        servers.removeAll { $0.id == server.id }
        saveNow()
    }

    public func createPlaylist(name: String, initialItems: [MediaItem] = []) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        playlists.insert(UserPlaylist(name: trimmed, items: initialItems), at: 0)
        saveNow()
    }

    public func addItem(_ item: MediaItem, to playlistID: String) {
        guard let idx = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        if !playlists[idx].items.contains(where: { $0.id == item.id }) {
            playlists[idx].items.append(item)
            saveNow()
        }
    }

    public func removePlaylist(_ playlist: UserPlaylist) {
        playlists.removeAll { $0.id == playlist.id }
        saveNow()
    }

    public func addIPTVSource(name: String, urlString: String, count: Int) {
        let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if let idx = iptvSources.firstIndex(where: { $0.urlString == trimmedURL }) {
            iptvSources[idx].name = name
            iptvSources[idx].channelCount = count
            iptvSources[idx].lastUpdatedAt = Date()
        } else {
            iptvSources.insert(IPTVPlaylistSource(name: name, urlString: trimmedURL, channelCount: count), at: 0)
        }
        saveNow()
    }

    public func removeIPTVSource(_ source: IPTVPlaylistSource) {
        iptvSources.removeAll { $0.id == source.id }
        saveNow()
    }

    public func clearHistory() {
        recentURLs.removeAll()
        progressByID.removeAll()
        saveNow()
    }
}
